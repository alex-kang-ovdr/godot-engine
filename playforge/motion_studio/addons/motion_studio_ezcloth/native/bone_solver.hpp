#pragma once
#include "collision_set.hpp"
#include <algorithm>
#include <cmath>
#include <vector>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/variant.hpp>

namespace godot {
// Each joint owns one virtual endpoint. Inputs and outputs are world poses;
// an endpoint is an offset in its joint's local frame, not a skeleton index.
class EzClothBoneSolver : public RefCounted {
    GDCLASS(EzClothBoneSolver, RefCounted)

    struct Joint {
        int parent = -1;
        Vector3 tip, current, previous;
        Transform3D input, last_input, sample, solved, output;
        Vector3 raw_origin, last_origin, shift;
        Vector3 pending_force;
        Quaternion swing;
    };
    std::vector<Joint> joints;
    PackedInt32Array surface_ids;
    PackedVector3Array offsets, targets;
    // Shared kinematic anchors may span independently simulated regions.
    struct FramePin { int index; Vector3 local; };
    std::vector<FramePin> frame_pins;
    std::vector<uint8_t> pin_mask;
    Transform3D pin_frame;
    void apply_frame_pins(Vector3 *dst) const {
        for (const auto &p : frame_pins) dst[p.index]=pin_frame.xform(p.local);
    }
    bool initialized = false;
    double tick = 1.0 / 60, remainder = 0;
    float slow_motion_factor=1.f;
    float wind_scale=1.f;
    Vector3 wind;
    float max_tip_travel = 0; // Metres from animated tip, zero disables the limit.
    float damping = .15f, stiffness = .08f, alpha = 1, limit = 0;
    float teleport = 1, rotation_cos = 0;
    int max_steps = 8;
    int64_t reset_id = 0;
    Ref<EzClothCollisionSet> collisions;
    float bone_radius = 0, soft_depth = 0, sync_gain = 1;
    int samples = 1;
    struct Sync {
        int source, target;
        Vector3 scale, direction, position, reference;
        float inner, outer, attenuation;
    };
    std::vector<Sync> links;
    Transform3D skeleton;
    bool drivers_ready = false;

    static bool parse_sync(const Variant &value,int size,std::vector<Sync> &result) {
        if (value.get_type()!=Variant::ARRAY) return false;
        Array list=value;
        using Set=EzClothCollisionSet;
        for (int i=0;i<list.size();++i) {
            if (list[i].get_type()!=Variant::DICTIONARY) return false;
            Dictionary d=list[i];
            Sync s{};
            Variant attenuate=d.get("attenuation",false);
            if (attenuate.get_type()!=Variant::BOOL) return false;
            if (!Set::index(d,"source",-1,s.source) || s.source<0 ||
                !Set::index(d,"target",-1,s.target) || s.target<0 || s.target>=size ||
                !Set::vector(d,"scale",Vector3(1,1,1),s.scale) ||
                !Set::vector(d,"direction",{},s.direction) ||
                !Set::scalar(d,"innerDistance",0,0,1.e6f,s.inner) ||
                !Set::scalar(d,"outerDistance",0,0,1.e6f,s.outer) ||
                !Set::scalar(d,"maxAttenuation",1,0,1,s.attenuation) ||
                (bool(attenuate) && s.outer<=s.inner)) return false;
            if (!bool(attenuate)) s.attenuation=0;
            for (int k=0;k<3;++k) if (s.direction[k]!=0 && std::abs(s.direction[k])!=1) return false;
            result.push_back(s);
        }
        return true;
    }

    void sync_pose(bool reset) {
        for (Joint &j:joints) j.shift=Vector3();
        for (Sync &s:links) {
            if (reset) s.reference=s.position;
            Vector3 offset=(s.position-s.reference)*s.scale;
            for (int k=0;k<3;++k) if (s.direction[k]*offset[k]<0) offset[k]=0;
            Joint &j=joints[s.target];
            if (s.attenuation>0) {
                float dist=skeleton.xform(s.position).distance_to(j.raw_origin);
                offset*=1-s.attenuation*std::clamp((dist-s.inner)/(s.outer-s.inner),0.f,1.f);
            }
            j.shift+=skeleton.basis.xform(offset)*(alpha*sync_gain);
        }
        for (Joint &j:joints) {
            if (j.parent<0) j.input.origin+=j.shift;
            else {
                const Joint &p=joints[j.parent];
                Vector3 rest=j.raw_origin-p.raw_origin, moved=rest+j.shift;
                j.input.origin=p.input.origin+(moved.length_squared()>1.e-14f ?
                    moved.normalized()*rest.length() : rest);
            }
        }
    }

    Quaternion swing_for(Vector3 arm,Vector3 delta) const {
        if (delta.length_squared()<=1.e-16f || limit<=0) return {};
        // Preserve small tip deflections from light winds and local forces.
        // The two-vector constructor snaps nearly parallel axes to identity.
        const Vector3 a=arm.normalized(), b=delta.normalized();
        const float cosine=a.dot(b);
        Quaternion q;
        if (cosine>.9999f) {
            const Vector3 c=a.cross(b);
            q=Quaternion(c.x,c.y,c.z,1.f+cosine).normalized();
        } else q=Quaternion(a,b);
        if (q.w<0) q=-q;
        float angle=q.get_angle();
        return angle>limit ? Quaternion().slerp(q,limit/angle) : q;
    }

    // Intermediate probes are massless. Feed their separation back to the
    // endpoint, then reapply the angular and length constraints.
    void constrain(Joint &j,Vector3 pivot,Vector3 arm) const {
        Vector3 axis=arm.normalized();
        Vector3 tangent=axis.cross(std::abs(axis.y)<.9f ? Vector3(0,1,0) : Vector3(0,0,1)).normalized();
        // Apply a compliant skin once. Repeated projection only protects the
        // inner radius, otherwise iterations turn a soft response rigid.
        for (int pass=soft_depth>0 ? -1 : 0;pass<16;++pass) {
            bool changed=false;
            for (int i=1;i<=samples;++i) {
                float f=float(i)/samples;
                Vector3 lever=j.swing.xform(arm)*f;
                Vector3 p=pivot+lever;
                const float radius=pass<0 ? bone_radius : bone_radius-soft_depth;
                Vector3 push=collisions->project(p,radius,tangent)-p;
                if (push.length_squared()<1.e-14f) continue;
                if (pass<0) {
                    const float depth=push.length();
                    push*=depth/(depth+soft_depth);
                }
                Vector3 adjusted=lever+push;
                if (lever.cross(push).length_squared()<1.e-14f*lever.length_squared())
                    adjusted+=tangent*push.length();
                j.swing=swing_for(arm,adjusted);
                changed=true;
            }
            if (!changed) break;
        }
    }

    static bool number(const Dictionary &d, const char *key, float fallback,
                       float lo, float hi, float &out) {
        Variant v = d.get(key, fallback);
        if (v.get_type() != Variant::FLOAT && v.get_type() != Variant::INT) return false;
        out = float(v);
        return std::isfinite(out) && out >= lo && out <= hi;
    }

    static bool valid_pose(const Transform3D &t) {
        if (!t.is_finite() || t.origin.length_squared() > 1.e12f) return false;
        // Positive, nonsingular orthogonal axes allow nonuniform rig scale.
        const Basis &b = t.basis;
        if (!(b.determinant() > 1.e-12f)) return false;
        for (int i = 0; i < 3; ++i) {
            Vector3 a = b.get_column(i), c = b.get_column((i+1)%3);
            if (a.length_squared() < 1.e-12f || a.length_squared() > 1.e8f ||
                std::abs(a.normalized().dot(c.normalized())) > .001f) return false;
        }
        return true;
    }

    // Parent motion propagates to each child exactly once. Keep the original
    // animated offset even for co-located pivots or several children.
    Transform3D follow_parent(const Joint &j, bool render) const {
        Transform3D t = render ? j.input : j.sample;
        if (j.parent >= 0) {
            const Joint &p = joints[j.parent];
            const Transform3D &before = render ? p.input : p.sample;
            const Transform3D &after = render ? p.output : p.solved;
            Basis turn = after.basis * before.basis.inverse();
            t.origin = after.origin + turn.xform(t.origin - before.origin);
            t.basis = turn * t.basis;
        }
        return t;
    }

    void integrate(float fraction, Vector3 force) {
        for (Joint &j : joints) {
            j.sample = fraction >= 1 ? j.input : j.last_input.interpolate_with(j.input, fraction);
            Transform3D base = follow_parent(j, false);
            Vector3 arm = base.basis.xform(j.tip);
            Vector3 predicted = j.current + (j.current-j.previous)*(1-damping) +
                force + j.pending_force*float(tick*tick);
            predicted = predicted.lerp(base.origin + arm, stiffness);
            j.swing = swing_for(arm,predicted-base.origin);
            if (collisions.is_valid() && !collisions->empty()) constrain(j,base.origin,arm);
            j.previous = j.current;
            j.solved = Transform3D(Basis(j.swing)*base.basis, base.origin);
            j.current = j.solved.xform(j.tip);
        }
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("set_driver_poses","poses","skeleton"), &EzClothBoneSolver::set_driver_poses);
        ClassDB::bind_method(D_METHOD("set_collision_set","set"), &EzClothBoneSolver::set_collision_set);
        ClassDB::bind_method(D_METHOD("get_collision_set"), &EzClothBoneSolver::get_collision_set);
        ClassDB::bind_method(D_METHOD("configure","parents","local_tips","settings"), &EzClothBoneSolver::configure);
        ClassDB::bind_method(D_METHOD("advance","world_pose","acceleration","dt","reset","animated_pose"), &EzClothBoneSolver::advance, DEFVAL(Array()));
        ClassDB::bind_method(D_METHOD("limit_tip_delta","delta"), &EzClothBoneSolver::limit_tip_delta);
        ClassDB::bind_method(D_METHOD("bind_surface","joints","local_points"), &EzClothBoneSolver::bind_surface);
        ClassDB::bind_method(D_METHOD("set_motion_options","settings"), &EzClothBoneSolver::set_motion_options);
        ClassDB::bind_method(D_METHOD("bind_surface_pins","indices","local_points"), &EzClothBoneSolver::bind_surface_pins);
        ClassDB::bind_method(D_METHOD("set_surface_pin_frame","frame"), &EzClothBoneSolver::set_surface_pin_frame);
        ClassDB::bind_method(D_METHOD("surface_targets"), &EzClothBoneSolver::surface_targets);
        ClassDB::bind_method(D_METHOD("set_slow_motion_factor","factor"), &EzClothBoneSolver::set_slow_motion_factor);
        ClassDB::bind_method(D_METHOD("get_slow_motion_factor"), &EzClothBoneSolver::get_slow_motion_factor);
        ADD_PROPERTY(PropertyInfo(Variant::FLOAT,"slow_motion_factor",PROPERTY_HINT_RANGE,"0.05,2,0.01"),"set_slow_motion_factor","get_slow_motion_factor");
        ClassDB::bind_method(D_METHOD("set_wind_scale","scale"), &EzClothBoneSolver::set_wind_scale);
        ClassDB::bind_method(D_METHOD("get_wind_scale"), &EzClothBoneSolver::get_wind_scale);
        ADD_PROPERTY(PropertyInfo(Variant::FLOAT,"wind_scale",PROPERTY_HINT_RANGE,"0,100,0.01"),"set_wind_scale","get_wind_scale");
        ClassDB::bind_method(D_METHOD("set_wind","wind"), &EzClothBoneSolver::set_wind);
        ClassDB::bind_method(D_METHOD("get_wind"), &EzClothBoneSolver::get_wind);
        ClassDB::bind_method(D_METHOD("apply_local_force","index","force"), &EzClothBoneSolver::apply_local_force);
        ClassDB::bind_method(D_METHOD("get_reset_id"), &EzClothBoneSolver::get_reset_id);
    }

public:
    float get_slow_motion_factor() const { return slow_motion_factor; }
    void set_slow_motion_factor(float value) {
        if (std::isfinite(value) && value>=.05f && value<=2.f) slow_motion_factor=value;
    }
    float get_wind_scale() const { return wind_scale; }
    void set_wind_scale(float value) {
        if (std::isfinite(value) && value>=0.f && value<=100.f) wind_scale=value;
    }
    Vector3 get_wind() const { return wind; }
    bool set_wind(Vector3 value) {
        if (!value.is_finite() || value.length_squared()>1.e12f) return false;
        wind=value;
        return true;
    }
    bool apply_local_force(int index,Vector3 force) {
        if (index<0 || index>=int(joints.size()) || !force.is_finite() ||
            force.length_squared()>1.e12f) return false;
        Vector3 combined=joints[index].pending_force+force;
        if (!combined.is_finite() || combined.length_squared()>1.e12f) return false;
        joints[index].pending_force=combined;
        return true;
    }
    void set_collision_set(const Ref<EzClothCollisionSet> &value) { collisions=value; }
    Ref<EzClothCollisionSet> get_collision_set() const { return collisions; }
    bool set_driver_poses(const Array &poses,Transform3D frame) {
        if (!EzClothCollisionSet::frame_valid(frame)) return false;
        for (int i=0;i<poses.size();++i)
            if (poses[i].get_type()!=Variant::TRANSFORM3D ||
                !EzClothCollisionSet::frame_valid(Transform3D(poses[i]))) return false;
        for (const Sync &s:links) if (s.source>=poses.size()) return false;
        if (collisions.is_valid() && !collisions->set_driver_poses(poses)) return false;
        skeleton=frame;
        if (!links.empty()) {
            Transform3D inverse=frame.affine_inverse();
            for (Sync &s:links) s.position=inverse.xform(Transform3D(poses[s.source]).origin);
        }
        drivers_ready=true;
        return true;
    }
    bool configure(const PackedInt32Array &parents, const PackedVector3Array &tips,
                   const Dictionary &settings) {
        if (parents.is_empty() || parents.size() != tips.size()) return false;
        float fps, damp, stiff, blend, degrees, distance, rotation, steps, travel;
        if (!number(settings,"targetFramerate",60,1,240,fps) ||
            !number(settings,"damping",.15f,0,1,damp) ||
            !number(settings,"stiffness",.08f,0,1,stiff) ||
            !number(settings,"alpha",1,0,1,blend) ||
            !number(settings,"angularLimit",45,0,180,degrees) ||
            !number(settings,"maxTipTravelM",0,0,1.e6f,travel) ||
            !number(settings,"teleportDistance",1,0,1.e6f,distance) ||
            !number(settings,"teleportRotation",120,0,180,rotation) ||
            !number(settings,"maxSubsteps",8,1,32,steps) || steps != std::floor(steps)) return false;
        std::vector<Joint> built(parents.size());
        for (int i=0; i<parents.size(); ++i) {
            if (parents[i] < -1 || parents[i] >= i || !tips[i].is_finite() ||
                tips[i].length_squared() < 1.e-10f || tips[i].length_squared() > 1.e6f) return false;
            built[i].parent = parents[i];
            built[i].tip = tips[i];
        }
        float radius, subdivisions, depth;
        std::vector<Sync> sync;
        Ref<EzClothCollisionSet> set;
        if (!number(settings,"boneRadius",0,0,100,radius) ||
            !number(settings,"collisionSoftDepthM",0,0,radius,depth) ||
            !number(settings,"collisionSubdivisions",0,0,8,subdivisions) ||
            subdivisions!=std::floor(subdivisions) ||
            !parse_sync(settings.get("syncBones",Array()),int(built.size()),sync)) return false;
        if (!EzClothCollisionSet::from_settings(settings,set)) return false;
        collisions=set;
        links.swap(sync);
        drivers_ready=false;
        bone_radius=radius;
        soft_depth=depth;
        sync_gain=1.f;
        samples=1+int(subdivisions);
        float configured_slow_motion, configured_wind_scale;
        if (!number(settings,settings.has("slowMotionFactor") ? "slowMotionFactor" : "slow_motion_factor",1,.05f,2.f,configured_slow_motion) ||
            !number(settings,settings.has("windScale") ? "windScale" : "wind_scale",1,0,100,configured_wind_scale)) return false;
        slow_motion_factor=configured_slow_motion;
        wind_scale=configured_wind_scale;
        wind=Vector3();
        joints.swap(built);
        tick = 1.0/fps;
        damping = damp;
        stiffness = stiff;
        alpha = blend;
        limit = Math::deg_to_rad(degrees);
        max_tip_travel = travel;
        teleport = distance;
        rotation_cos = rotation > 0 ? std::cos(Math::deg_to_rad(rotation)*.5f) : 0;
        max_steps = int(steps);
        initialized = false;
        frame_pins.clear();
        pin_mask.clear();
        surface_ids.clear();
        offsets.clear();
        targets.clear();
        return true;
    }

    // Update response without losing joint history, contacts or bound surfaces.
    bool set_motion_options(const Dictionary &settings) {
        float damp, stiff, blend, degrees, depth, gain;
        if (joints.empty() ||
            !number(settings,"damping",damping,0,1,damp) ||
            !number(settings,"stiffness",stiffness,0,1,stiff) ||
            !number(settings,"alpha",alpha,0,1,blend) ||
            !number(settings,"angularLimit",Math::rad_to_deg(limit),0,180,degrees) ||
            !number(settings,"collisionSoftDepthM",soft_depth,0,bone_radius,depth) ||
            !number(settings,"syncGain",sync_gain,0,2,gain)) return false;
        damping=damp;
        stiffness=stiff;
        alpha=blend;
        limit=Math::deg_to_rad(degrees);
        soft_depth=depth;
        sync_gain=gain;
        return true;
    }

    Vector3 limit_tip_delta(Vector3 delta) const {
        return max_tip_travel > 0 ? delta.limit_length(max_tip_travel) : delta;
    }
    bool solve(const Array &pose, Vector3 acceleration, double dt, bool reset, const Array &animated_pose) {
        if (!animated_pose.is_empty()) {
            if (animated_pose.size() != pose.size()) return false;
            for (int i=0; i<pose.size(); ++i)
                if (animated_pose[i].get_type()!=Variant::TRANSFORM3D || !valid_pose(animated_pose[i])) return false;
        }
        if ((!links.empty() && !drivers_ready) || (collisions.is_valid() && !collisions->ready())) return false;
        if (joints.empty() || pose.size() != int(joints.size()) || !std::isfinite(dt) ||
            dt < 0 || !acceleration.is_finite() || acceleration.length_squared() > 1.e12f) return false;
        reset = reset || !initialized || dt == 0;
        for (int i=0; i<pose.size(); ++i) {
            if (pose[i].get_type() != Variant::TRANSFORM3D) return false;
            Joint &j = joints[i];
            j.input = pose[i];
            if (!valid_pose(j.input)) return false;
            j.raw_origin=j.input.origin;
            if (reset || j.parent >= 0) continue;
            if (teleport > 0 && j.input.origin.distance_squared_to(j.last_origin) > teleport*teleport)
                reset = true;
            if (rotation_cos > 0 && std::abs(j.input.basis.get_rotation_quaternion().dot(
                    j.last_input.basis.get_rotation_quaternion())) < rotation_cos) reset = true;
        }
        if (!links.empty() && alpha>0) sync_pose(reset);
        if (reset) {
            ++reset_id;
            remainder = 0;
            for (Joint &j : joints) {
                j.current = j.previous = j.input.xform(j.tip);
                j.swing = Quaternion();
                j.pending_force=Vector3();
            }
        } else {
            const double elapsed = std::min(dt*slow_motion_factor, tick * max_steps);
            double total = remainder + elapsed;
            int count = std::min(max_steps, int(std::floor(total/tick + 1.e-6)));
            for (int s=0; s<count; ++s) {
                double fraction = ((s+1)*tick - remainder)/elapsed;
                integrate(float(std::clamp(fraction,0.0,1.0)), (acceleration+wind*wind_scale)*float(tick*tick));
            }
            if (count>0) for (Joint &j:joints) j.pending_force=Vector3();
            remainder = std::max(0.0,total - count*tick);
        }
        for (int i=0; i<pose.size(); ++i) {
            Joint &j=joints[i];
            j.output = j.input;
            if (!reset && alpha > 0) {
                j.output = follow_parent(j, true);
                j.output.basis = Basis(Quaternion().slerp(j.swing,alpha))*j.output.basis;
            }
            // Limit the published frame before children, surface pins and skinning
            // consume it. Contact offsets and Sync count toward the same budget.
            if (max_tip_travel > 0) {
                const Vector3 rest_tip = animated_pose.is_empty()
                    ? j.raw_origin + Transform3D(pose[i]).basis.xform(j.tip)
                    : Transform3D(animated_pose[i]).xform(j.tip);
                const Vector3 delta = j.output.xform(j.tip) - rest_tip;
                if (delta.length_squared() > max_tip_travel * max_tip_travel)
                    j.output.origin += limit_tip_delta(delta) - delta;
            }
            j.last_input = j.input;
            j.last_origin = j.raw_origin;
        }
        initialized = true;
        return true;
    }

    Array advance(const Array &pose, Vector3 acceleration, double dt, bool reset, const Array &animated_pose=Array()) {
        if (!solve(pose,acceleration,dt,reset,animated_pose)) return {};
        Array out;
        out.resize(joints.size());
        for (int i=0; i<out.size(); ++i) out[i] = joints[i].output;
        return out;
    }

    // A rigid attachment per target is enough for patches and pinned ribbons.
    // No mesh scan, skeleton lookup or inverse bind calculation during solve.
    bool bind_surface(const PackedInt32Array &ids, const PackedVector3Array &points) {
        if (ids.is_empty() || ids.size() != points.size()) return false;
        for (int i=0; i<ids.size(); ++i)
            if (ids[i] < 0 || ids[i] >= int(joints.size()) || !points[i].is_finite() ||
                points[i].length_squared() > 1.e12f) return false;
        frame_pins.clear();
        pin_mask.clear();
        surface_ids = ids;
        offsets = points;
        targets.resize(ids.size());
        return true;
    }

    bool bind_surface_pins(const PackedInt32Array &indices, const PackedVector3Array &points) {
        if (indices.size()!=points.size() || indices.size()>surface_ids.size()) return false;
        std::vector<FramePin> pins;
        std::vector<uint8_t> mask(indices.is_empty() ? 0 : surface_ids.size(),0);
        for (int k=0;k<indices.size();++k) {
            const int i=indices[k];
            if (i<0 || i>=surface_ids.size() || mask[i] || !points[k].is_finite()) return false;
            pins.push_back({i,points[k]});
            mask[i]=1;
        }
        frame_pins.swap(pins);
        pin_mask.swap(mask);
        pin_frame=Transform3D();
        return true;
    }
    bool set_surface_pin_frame(Transform3D frame) {
        if (!frame.is_finite()) return false;
        pin_frame=frame;
        return true;
    }
    const uint8_t *surface_pin_mask() const { return pin_mask.empty() ? nullptr : pin_mask.data(); }

    PackedVector3Array surface_targets() {
        if (!initialized || surface_ids.is_empty()) return {};
        Vector3 *dst = targets.ptrw();
        for (int i=0; i<surface_ids.size(); ++i)
            dst[i] = joints[surface_ids[i]].output.xform(offsets[i]);
        apply_frame_pins(dst);
        return targets;
    }
    // Apply bind-local offsets before transforming. Never mutate the shared
    // binding: more than one surface can read the same joint outputs.
    PackedVector3Array shifted_targets(const std::vector<float> &weights, Vector3 delta) {
        if (!initialized || surface_ids.is_empty() || weights.size()!=size_t(surface_ids.size())) return {};
        Vector3 *dst = targets.ptrw();
        for (int i=0; i<surface_ids.size(); ++i)
            dst[i] = joints[surface_ids[i]].output.xform(offsets[i] + delta * weights[i]);
        apply_frame_pins(dst);
        return targets;
    }
    // Use the animated axis before Sync Bone displacement and contact response.
    bool input_axis(int a, int b, Vector3 &axis) const {
        if (!initialized || a < 0 || b < 0 || a >= int(joints.size()) || b >= int(joints.size())) return false;
        axis = joints[a].raw_origin - joints[b].raw_origin;
        return true;
    }
    int64_t get_reset_id() const { return reset_id; }
};
} // namespace godot
