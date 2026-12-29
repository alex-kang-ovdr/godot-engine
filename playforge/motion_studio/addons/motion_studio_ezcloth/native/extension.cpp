#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <chrono>

using namespace godot;
#include "bone_mapping.hpp"
#include "surface_frame.hpp"
#include "bone_solver.hpp"
#include "ribbon_constraints.hpp"
#include "free_sheet.hpp"
#include "surface_projection.hpp"
#include "constraint_profile.hpp"
#include "packed_substeps.hpp"
#include "part_rest.hpp"
#include "lod_contacts.hpp"

// Animated anchors, colliders and per-vertex travel limits share one solver.
// Optional SimMesh skinning runs once per palette update, outside substeps.
using ez::Vec;

namespace {
Vec cm(Vector3 v) { return {100*v.x,100*v.y,100*v.z}; }
Vector3 metres(Vec v) { return Vector3(v.x,v.y,v.z)*.01f; }
float option(const Dictionary &d, const char *key, float fallback, float lo=0, float hi=1) {
    Variant v=d.get(key,fallback);
    if (v.get_type()!=Variant::FLOAT && v.get_type()!=Variant::INT) return fallback;
    float f=v;
    return std::isfinite(f) ? std::clamp(f,lo,hi) : fallback;
}
bool iteration_option(const Dictionary &d, const char *key, int &out) {
    if (!d.has(key)) { out=1; return true; }
    const Variant value=d[key];
    if (value.get_type()!=Variant::INT || int64_t(value)<1 || int64_t(value)>8) return false;
    out=int(value);
    return true;
}
bool pass_option(const Dictionary &d, const char *key, int &out) {
    if (!d.has(key)) { out=1; return true; }
    const Variant value=d[key];
    if (value.get_type()!=Variant::INT || int64_t(value)<1 || int64_t(value)>3) return false;
    out=int(value);
    return true;
}
bool valid(Vector3 v) { return v.is_finite() && v.length_squared()<1.e12f; }
}

class EzClothSolver : public RefCounted {
    GDCLASS(EzClothSolver, RefCounted)
    // Weak, same-thread dependency. Reconfiguration invalidates all prior indices.
    struct ParentPin { int child, source; };
    std::vector<ParentPin> parent_pins;
    uint64_t parent_id=0, parent_revision=0, topology_revision=0;
    EzClothSolver *pin_parent() const {
        return parent_id ? Object::cast_to<EzClothSolver>(ObjectDB::get_instance(parent_id)) : nullptr;
    }
    ez::Surface cloth;
    struct SkinPoint {
        Vector3 rest, normal;
        int ids[4]{};
        float weights[4]{};
        int count=0;
    };
    std::vector<SkinPoint> skin;
    std::vector<Transform3D> palette;
    std::vector<Basis> normal_palette;
    PackedVector3Array reference_positions, reference_normals;
    int palette_size=0;
    Vector3 wind;
    float wind_scale=1.f;
    // Optional per-particle radii for the shared world-space collision set.
    std::vector<float> contact_radii_m;
    int contact_iterations=1;
    // Optional for tightly constrained surfaces. Direct vertex contacts take
    // priority, and adjacent virtual samples share one correction per vertex.
    struct VirtualContact { Vec delta{}, dv{}; float depth2=0; };
    std::vector<VirtualContact> virtual_contacts;
    bool sliding_contacts=false;
    bool history_friction=false, pre_contacts=false;
    float pinch_radius=-1.f, anti_pinch=0;
    // Triangle is the legacy combined mode. Separate predicates keep the two
    // individual sampling passes mutually exclusive in the detail selector.
    // Deprecated: Edge (midpoint only) is retained for existing API callers.
    enum class Samples { Off, Edge, Centroid, Triangle };
    bool sample_edges() const { return samples==Samples::Edge || samples==Samples::Triangle; }
    bool sample_centroids() const { return samples==Samples::Centroid || samples==Samples::Triangle; }
    Samples samples=Samples::Off;
    int virtual_hits=0, pinched_count=0;
    std::vector<uint8_t> pinched_mask;
    float projection_speed=0;
    struct ProjectionLimit {
        int index;
        float radius;
        Vector3 normal;
        float minimum, strength;
    };
    std::vector<ProjectionLimit> projection_limits;
    bool surface_min_enabled=false;
    float min_slack_cm=-1.f; // Negative selects authored per-particle offsets.
    Vector3 rest_offset;
    int soft_mask=0;
    struct RegionPair {
        int a, b;
        float gap;
        Vector3 local_axis, axis;
        int bone_a=-1, bone_b=-1;
    };
    std::vector<RegionPair> region_pairs;
    std::vector<Vector3> region_shifts;
    bool separation_enabled=true;

    bool configure_pairs(const Dictionary &volume) {
        if (!volume.has("separation")) return true;
        if (volume["separation"].get_type()!=Variant::ARRAY) return false;
        const Array pairs=volume["separation"];
        const auto &regions=cloth.sim.volume;
        if (pairs.size()>regions.count()/2) return false;
        std::vector<int> owners(cloth.weights.size(),-1);
        for (int i=0; i<pairs.size(); ++i) {
            if (pairs[i].get_type()!=Variant::DICTIONARY) return false;
            const Dictionary d=pairs[i];
            if (d.size()!=3 || d.get("regions",Variant()).get_type()!=Variant::PACKED_INT32_ARRAY) return false;
            const PackedInt32Array ids=d["regions"];
            if (ids.size()!=2 || !regions.claim_region(ids[0],owners) || !regions.claim_region(ids[1],owners)) return false;
            Variant gap=d.get("gapM",Variant());
            if (gap.get_type()!=Variant::FLOAT && gap.get_type()!=Variant::INT) return false;
            RegionPair pair{ids[0],ids[1],float(gap),{},{}};
            if (!std::isfinite(pair.gap) || pair.gap<0) return false;
            if (d.get("axisBones",Variant()).get_type()==Variant::PACKED_INT32_ARRAY) {
                const PackedInt32Array bones=d["axisBones"];
                if (bones.size()!=2 || bones[0]<0 || bones[1]<0 || bones[0]==bones[1]) return false;
                pair.bone_a=bones[0];
                pair.bone_b=bones[1];
            } else {
                if (d.get("axisLocal",Variant()).get_type()!=Variant::VECTOR3) return false;
                pair.local_axis=d["axisLocal"];
                if (!valid(pair.local_axis) || pair.local_axis.length_squared()<1.e-14f) return false;
            }
            region_pairs.push_back(pair);
        }
        region_shifts.resize(regions.count());
        return true;
    }

    bool configure_soft(const Dictionary &settings) {
        soft_mask=0;
        rest_offset=Vector3();
        if (!settings.has("softBody")) return true;
        if (settings["softBody"].get_type()!=Variant::DICTIONARY) return false;
        const Dictionary data=settings["softBody"];
        auto &sim=cloth.sim;
        auto read=[](const Dictionary &d,const char *key,float &out) {
            if (!d.has(key)) return true;
            Variant v=d[key];
            if (v.get_type()!=Variant::FLOAT && v.get_type()!=Variant::INT) return false;
            out=float(v);
            return out>=0 && out<=1;
        };
        int fields=0;
        if (data.has("restOffsetLocalM")) {
            // Authored constraint profiles already specify independent bind lengths.
            if (settings.has("constraintProfile") || data["restOffsetLocalM"].get_type()!=Variant::VECTOR3) return false;
            rest_offset=Vector3(data["restOffsetLocalM"]);
            if (!valid(rest_offset)) return false;
            for (size_t i=0; i<sim.current.size(); ++i)
                sim.current[i]+=from_world(rest_offset)*cloth.weights[i];
            soft_mask|=1;
            ++fields;
        }
        if (data.has("nonlinearStretch")) {
            if (data["nonlinearStretch"].get_type()!=Variant::DICTIONARY) return false;
            const Dictionary d=data["nonlinearStretch"];
            auto &c=sim.curve;
            if (!read(d,"start",c.start) || !read(d,"end",c.end) || c.start>=c.end ||
                !read(d,"low",c.low) || !read(d,"high",c.high) || c.low>c.high) return false;
            c.enabled=true;
            soft_mask|=2;
            ++fields;
        }
        if (data.has("volume")) {
            if (data["volume"].get_type()!=Variant::DICTIONARY) return false;
            const Dictionary d=data["volume"];
            if (d.has("boundary") && d["boundary"].get_type()!=Variant::STRING) return false;
            const String boundary=d.get("boundary","closed");
            float depth=.03f;
            sim.volume_strength=.8f;
            if ((boundary!="closed" && boundary!="back") || !read(d,"strength",sim.volume_strength) ||
                !read(d,"depthM",depth) || depth<=0 || sim.volume_strength<=0) return false;
            soft_mask|=4;
            ++fields;
        }
        return fields==data.size();
    }
    ez::LodContacts lod;
    Dictionary baseline, overrides;
    int passes=1;
    double step_us=0;
    ez::SurfaceProjection projection;
    ez::ConstraintProfile profile;
    // Clip inputs and source constraints use SI. Legacy links use centimetres.
    struct Stitch { int a,b; float maximum,strength; };
    std::vector<Stitch> stitches;
    void project_stitches() {
        auto &sim=cloth.sim;
        for (const auto &s:stitches) {
            const float wa=sim.inv_mass[s.a], wb=sim.inv_mass[s.b];
            const Vec d=sim.current[s.b]-sim.current[s.a];
            const float sq=ez::dot(d,d);
            if (wa+wb<=0 || sq<=s.maximum*s.maximum) continue;
            // Rebase history too: closing a seam must not launch either endpoint.
            const Vec delta=d*((1.f-s.maximum/std::sqrt(sq))*s.strength/(wa+wb));
            sim.current[s.a]+=delta*wa;
            sim.previous[s.a]+=delta*wa;
            sim.current[s.b]+=delta*(-wb);
            sim.previous[s.b]+=delta*(-wb);
        }
    }
    float units=100;
    Vec from_world(Vector3 v) const { return {units*v.x,units*v.y,units*v.z}; }
    Vector3 to_world(Vec v) const { return units==1 ? Vector3(v.x,v.y,v.z) : metres(v); }
    PackedFloat32Array transfer_motion;
    Transform3D motion_delta(Transform3D frame, float dt) const {
        if (transfer_motion.is_empty()) return {};
        auto blend=[&](int i, float speed) {
            const float *v=transfer_motion.ptr()+i;
            if (!v[0]) return 0.f;
            if (speed>=v[2]) return v[4];
            if (speed<=v[1]) return v[3];
            return v[3]+(v[4]-v[3])*((speed-v[1])/(v[2]-v[1]));
        };
        Vector3 shift=frame.origin-origin;
        Quaternion q=(frame.basis*basis.transposed()).get_rotation_quaternion();
        float angle=2*std::acos(std::min(1.f,std::abs(float(q.w))));
        float t=blend(1,shift.length()/dt), r=blend(6,angle*57.29578f/dt);
        if (t==0 && r==0) return {};
        Basis turn(Quaternion().slerp(q,r));
        return {turn,(origin+shift*t-turn.xform(origin))*units};
    }
    struct Attachment {
        int vertex, count, ids[9];
        float radius, weight[9];
    };
    std::vector<Attachment> attachments;
    struct Face {
        int vertex, index, a, b, c;
        float u, v, w, height;
    };
    std::vector<Face> faces;
    int display_count=0;
    int64_t render_count=0, transfer_ns=0, skin_ns=0;
    int64_t elapsed = 0;
    ez::PackedSubsteps substeps;
    ez::PartRest rest;
    bool partial_sleep=false;
    float damping=0, pull=0, follow=0, rotation=0, teleport=0, frame_rate=60, friction=.2f;
    float standard_k=.98f, stretch_k=.78f, bend_k=.22f;
    float reference_pose_k=0, reference_pose_max_cm=-1, reference_pose_normal_k=1, reference_pose_min_normal_cm=0, reference_pose_max_normal_cm=-10;
    bool packed_constraints=false;
    int64_t last_advance_ns=0;
    Ref<EzClothBoneSolver> bone_source;
    Ref<EzClothCollisionSet> collision_set;
    int64_t bone_reset_id = -1;
    int steps=3, width=8, rail=0, sim_mode=0;
    bool reference_pose_off=false;
    bool enable_standard=true, stretch=true, enable_bend=true, enable_reference_pose=false, ready=false;
    float previous_dt=0;
    float slow_motion_factor=1.f;
    Vector3 origin;
    Basis basis;
    std::vector<ez::Capsule> last, shapes, interpolated;

    static const char *pose_enabled_key(const Dictionary &settings) {
        return ez::pose_key(settings, {"enableDistanceSpring", "enable_distance_spring", "enableReferencePose", "enable_reference_pose", "enableDistance", "enable_distance", "enableLocalRange", "enable_local_range"});
    }

    void apply_tuning_options(const Dictionary &settings) {
        cloth.slack=option(settings,"allowedStretch",.04f,0,2.f);
        cloth.radius=option(settings,"particleRadius",1,0,100);
        friction=option(settings,"particleFriction",.2f);
        sliding_contacts=settings.get("slidingContacts",false);
        projection_speed=option(settings,"projectionSpeedMps",0,0,100);
        enable_standard=settings.get("enableStandard",true);
        stretch=settings.get("enableStretch",true);
        enable_bend=settings.get("enableBend",true);
        enable_reference_pose=settings.get(pose_enabled_key(settings),false);
        // Legacy distance options select a solver path. An explicit Ref Pos OFF
        // also disables the target pull and the final projection on that path.
        reference_pose_off=!bool(settings.get("enableDistanceSpring",settings.get("enable_distance_spring",settings.get("enableReferencePose",settings.get("enable_reference_pose",true)))));
        standard_k=option(settings,"standardStiffness",.98f);
        stretch_k=option(settings,"stretchStiffness",.78f);
        bend_k=option(settings,"bendStiffness",.22f);
        // Bake the editor's soft bend angle once, before packing either topology.
        if (bend_k>0 && settings.has("bendMaxAngleDeg")) {
            const float angle=option(settings,"bendMaxAngleDeg",180.f,1.f,180.f);
            const float adjusted=std::min(1.f,bend_k*(1.f+(180.f-angle)/180.f*.45f));
            profile.bend_gain=adjusted/bend_k;
            bend_k=adjusted;
        }
        reference_pose_k=option(settings,ez::pose_key(settings, {"distanceSpringStiffness", "referencePoseStiffness", "reference_pose_stiffness", "distanceStiffness", "distance_stiffness", "localRangeStiffness", "local_range_stiffness"}),0.f);
        reference_pose_max_cm=option(settings,ez::pose_key(settings, {"distanceSpringMaxCm", "referencePoseMaxCm", "reference_pose_max_cm", "distanceMaxCm", "distance_max_cm", "localRangeMaxCm", "local_range_max_cm"}),-1.f,-1.f,1000.f);
        reference_pose_normal_k=option(settings,ez::pose_key(settings, {"distanceSpringNormalStiffness", "referencePoseNormalStiffness", "reference_pose_normal_stiffness", "distanceNormalStiffness", "distance_normal_stiffness", "localRangeNormalStiffness", "local_range_normal_stiffness"}),1.f);
        reference_pose_min_normal_cm=option(settings,ez::pose_key(settings, {"distanceSpringMinNormalCm", "referencePoseMinNormalCm", "reference_pose_min_normal_cm", "distanceMinNormalCm", "distance_min_normal_cm", "localRangeMinNormalCm", "local_range_min_normal_cm"}),0.f,-10.f,100.f);
        reference_pose_max_normal_cm=option(settings,ez::pose_key(settings, {"distanceSpringMaxNormalCm", "referencePoseMaxNormalCm", "reference_pose_max_normal_cm", "distanceMaxNormalCm", "distance_max_normal_cm", "localRangeMaxNormalCm", "local_range_max_normal_cm"}),-10.f,-10.f,100.f);
        damping=option(settings,"damping",.054f);
        pull=option(settings,"stiffness",.016f);
        follow=option(settings,"worldDampingLocation",.3f);
        rotation=option(settings,"worldDampingRotation",.2f);
        teleport=bool(settings.get("resetAfterTeleport",true)) ? option(settings,"teleportVelocity",1500,0,1.e6f) : 0;
        frame_rate=option(settings,"targetFramerate",60,1,240);
        steps=int(option(settings,"subSteps",settings.has("constraintProfile") ? 1 : 3,1,16));
        sim_mode=int(option(settings,"simulationMethod",0,0,2));
        width=int(option(settings,"particleWidth",8,1,8));
        if (width!=4 && width!=8) width=1;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("get_soft_body_version"),&EzClothSolver::get_soft_body_version);
        ClassDB::bind_method(D_METHOD("get_soft_body_stats"),&EzClothSolver::get_soft_body_stats);
        ClassDB::bind_method(D_METHOD("set_region_separation_enabled","enabled"),&EzClothSolver::set_region_separation_enabled);
        ClassDB::bind_method(D_METHOD("get_region_shift","region"),&EzClothSolver::get_region_shift);
        ClassDB::bind_method(D_METHOD("set_lod_settings","settings"),&EzClothSolver::set_lod_settings);
        ClassDB::bind_method(D_METHOD("set_collision_lod","level"),&EzClothSolver::set_collision_lod);
        ClassDB::bind_method(D_METHOD("set_triangle_contact","enabled"),&EzClothSolver::set_triangle_contact);
        ClassDB::bind_method(D_METHOD("set_collision_measurement","enabled"),&EzClothSolver::set_collision_measurement);
        ClassDB::bind_method(D_METHOD("get_collision_stats"),&EzClothSolver::get_collision_stats);
        ClassDB::bind_method(D_METHOD("set_collision_set","set"),&EzClothSolver::set_collision_set);
        ClassDB::bind_method(D_METHOD("get_collision_set"),&EzClothSolver::get_collision_set);
        ClassDB::bind_method(D_METHOD("set_standard_rest_scale","scale"),&EzClothSolver::set_standard_rest_scale);
        ClassDB::bind_method(D_METHOD("get_standard_rest_scale"),&EzClothSolver::get_standard_rest_scale);
        ClassDB::bind_method(D_METHOD("set_slow_motion_factor","factor"),&EzClothSolver::set_slow_motion_factor);
        ClassDB::bind_method(D_METHOD("get_slow_motion_factor"),&EzClothSolver::get_slow_motion_factor);
        ADD_PROPERTY(PropertyInfo(Variant::FLOAT,"slow_motion_factor",PROPERTY_HINT_RANGE,"0.05,2,0.01"),"set_slow_motion_factor","get_slow_motion_factor");
        ClassDB::bind_method(D_METHOD("set_mass_scale","scale"),&EzClothSolver::set_mass_scale);
        ClassDB::bind_method(D_METHOD("set_wind","wind"),&EzClothSolver::set_wind);
        ClassDB::bind_method(D_METHOD("get_wind"),&EzClothSolver::get_wind);
        ClassDB::bind_method(D_METHOD("set_wind_scale","scale"),&EzClothSolver::set_wind_scale);
        ClassDB::bind_method(D_METHOD("get_wind_scale"),&EzClothSolver::get_wind_scale);
        ADD_PROPERTY(PropertyInfo(Variant::FLOAT,"wind_scale",PROPERTY_HINT_RANGE,"0,100,0.01"),"set_wind_scale","get_wind_scale");
        ClassDB::bind_method(D_METHOD("apply_local_force","index","force"),&EzClothSolver::apply_local_force);
        ClassDB::bind_method(D_METHOD("set_stitches","rows"),&EzClothSolver::set_stitches);
        ClassDB::bind_method(D_METHOD("bind_parent_fixed_points","parent","children","sources"),&EzClothSolver::bind_parent_fixed_points);
        ClassDB::bind_method(D_METHOD("clear_parent_fixed_points"),&EzClothSolver::clear_parent_fixed_points);
        ClassDB::bind_method(D_METHOD("set_dynamic_attachment","index","target","strength"),&EzClothSolver::set_dynamic_attachment,DEFVAL(1.f));
        ClassDB::bind_method(D_METHOD("remove_dynamic_attachment","index"),&EzClothSolver::remove_dynamic_attachment);
        ClassDB::bind_method(D_METHOD("clear_dynamic_attachments"),&EzClothSolver::clear_dynamic_attachments);
        ClassDB::bind_method(D_METHOD("get_particle_mass","index"),&EzClothSolver::get_particle_mass);
        ClassDB::bind_method(D_METHOD("configure","vertices","triangles","weights","settings"),&EzClothSolver::configure);
        ClassDB::bind_method(D_METHOD("skin_proxy","vertices","joints","weights","transforms"),&EzClothSolver::skin_proxy);
        ClassDB::bind_method(D_METHOD("read_skin_ns"),&EzClothSolver::read_skin_ns);
        ClassDB::bind_method(D_METHOD("bind_render","ids","weights","travel_cm"),&EzClothSolver::bind_render);
        ClassDB::bind_method(D_METHOD("bind_triangles","rows","count"),&EzClothSolver::bind_triangles);
        ClassDB::bind_method(D_METHOD("transfer_motion","skin","animated"),&EzClothSolver::transfer_clip);
        ClassDB::bind_method(D_METHOD("transfer","skin"),&EzClothSolver::transfer);
        ClassDB::bind_method(D_METHOD("read_transfer_ns"),&EzClothSolver::read_transfer_ns);
        ClassDB::bind_method(D_METHOD("set_collider_frames","frames"),&EzClothSolver::set_collider_frames);
        ClassDB::bind_method(D_METHOD("set_projection_limits","indices","radii","planes"),&EzClothSolver::set_projection_limits);
        ClassDB::bind_method(D_METHOD("read_reference_spheres"),&EzClothSolver::read_reference_spheres);
        ClassDB::bind_method(D_METHOD("read_constraint_lines","mode"),&EzClothSolver::read_constraint_lines);
        ClassDB::bind_method(D_METHOD("read_particle_states"),&EzClothSolver::read_particle_states);
        ClassDB::bind_method(D_METHOD("finish_projection","positions","indices"),&EzClothSolver::finish_projection);
        ClassDB::bind_method(D_METHOD("bind_reference_skin","positions","normals","indices","weights"),&EzClothSolver::bind_reference_skin);
        ClassDB::bind_method(D_METHOD("update_reference_pose","palette","skinned"),&EzClothSolver::update_reference_pose);
        ClassDB::bind_method(D_METHOD("clear_reference_skin"),&EzClothSolver::clear_reference_skin);
        ClassDB::bind_method(D_METHOD("get_reference_positions"),&EzClothSolver::get_reference_positions);
        ClassDB::bind_method(D_METHOD("get_reference_normals"),&EzClothSolver::get_reference_normals);
        ClassDB::bind_method(D_METHOD("set_reference_normals","normals"),&EzClothSolver::set_reference_normals);
        ClassDB::bind_method(D_METHOD("read_ns"),&EzClothSolver::read_ns);
        ClassDB::bind_method(D_METHOD("read_spring_counts"),&EzClothSolver::read_spring_counts);
        ClassDB::bind_method(D_METHOD("read_last_advance_ns"),&EzClothSolver::read_last_advance_ns);
        ClassDB::bind_method(D_METHOD("update_settings","settings"),&EzClothSolver::update_settings);
        ClassDB::bind_method(D_METHOD("set_layered_pressure","links","options"),&EzClothSolver::set_layered_pressure);
        ClassDB::bind_method(D_METHOD("remove_layered_vertices","indices"),&EzClothSolver::remove_layered_vertices);
        ClassDB::bind_method(D_METHOD("read_layered_state"),&EzClothSolver::read_layered_state);
        ClassDB::bind_method(D_METHOD("set_layered_external_links","links"),&EzClothSolver::set_layered_external_links);
        ClassDB::bind_method(D_METHOD("set_layered_internal_links","links"),&EzClothSolver::set_layered_internal_links);
        ClassDB::bind_method(D_METHOD("bind_layered_external","inner_rest","inner_triangles","options"),&EzClothSolver::bind_layered_external);
        ClassDB::bind_method(D_METHOD("update_layered_reference","inner_positions"),&EzClothSolver::update_layered_reference);
        ClassDB::bind_method(D_METHOD("clear_layered_links"),&EzClothSolver::clear_layered_links);
        ClassDB::bind_method(D_METHOD("read_layered_stats"),&EzClothSolver::read_layered_stats);
        ClassDB::bind_method(D_METHOD("advance","targets","capsules","transform","acceleration","dt","reset"),&EzClothSolver::advance);
        ClassDB::bind_method(D_METHOD("advance_from_bones","bones","capsules","transform","acceleration","dt","reset"),&EzClothSolver::advance_from_bones);
    }

public:
    bool set_collision_lod(int level) {
        if (level< -1 || level>4) return false;
        if (level!=lod.level) { last.clear(); lod.set_level(level); }
        return true;
    }
    bool set_triangle_contact(bool enabled) { lod.triangles=enabled; return true; }
    void set_collision_measurement(bool enabled) { lod.measure=enabled; }
    Dictionary get_collision_stats() const {
        Dictionary out;
        out["serial"]=int64_t(lod.serial);
        out["particles"]=lod.particle_count(cloth.sim);
        out["contacts"]=int64_t(lod.stats.contacts);
        out["virtual_contacts"]=virtual_hits;
        out["pinched_particles"]=pinched_count;
        out["plane_tests"]=int64_t(lod.stats.plane_tests);
        out["collision_us"]=lod.contact_us;
        out["cloth_us"]=step_us;
        out["penetration_mm"]=lod.penetration;
        out["gap_sum_mm"]=lod.gap;
        out["samples"]=lod.samples;
        out["level"]=lod.level;
        out["iterations"]=passes;
        out["sub_steps"]=steps;
        out["part_sleeping"]=rest.sleeping;
        out["hz"]=frame_rate;
        return out;
    }
    bool set_lod_settings(const Dictionary &settings) {
        if (!ready) return false;
        if (overrides==settings) return true;
        Dictionary opts=baseline.duplicate();
        const char *keys[]={"target_framerate","sub_steps","enable_standard","enable_stretch","enable_bend"};
        const char *native[]={"targetFramerate","subSteps","enableStandard","enableStretch","enableBend"};
        for (int i=0;i<5;++i) if (settings.has(keys[i])) opts[native[i]]=settings[keys[i]];
        const auto pose_key=pose_enabled_key(settings);
        if (settings.has(pose_key)) opts["enableDistanceSpring"]=settings[pose_key];
        if (profile.active) {
            // Authored graphs have one solve and their own constraint weights.
            frame_rate=option(opts,"targetFramerate",60,1,240);
        } else {
            if (!prepare_constraints(opts)) return false;
            passes=int(option(settings,"iterations",1,1,64));
        }
        overrides=settings.duplicate();
        return true;
    }
    void set_collision_set(const Ref<EzClothCollisionSet> &set) { collision_set=set; }
    Ref<EzClothCollisionSet> get_collision_set() const { return collision_set; }
    bool set_collider_frames(const Array &values) { return profile.set_frames(values); }
    PackedVector3Array get_reference_positions() const { return reference_positions; }
    PackedVector3Array get_reference_normals() const { return reference_normals; }
    void clear_reference_skin() {
        skin.clear();
        palette_size=0;
        cloth.distance_targets.clear();
        reference_positions.clear();
        reference_normals.clear();
    }
    bool bind_reference_skin(const PackedVector3Array &points, const PackedVector3Array &normals,
            const PackedInt32Array &ids, const PackedFloat32Array &weights) {
        const int n=points.size();
        if (!ready || !n || n!=int(cloth.targets.size()) || normals.size()!=n ||
            ids.size()!=weights.size() || ids.size()%n || ids.size()<n || ids.size()>4LL*n) return false;
        const int stride=ids.size()/n;
        std::vector<SkinPoint> next(n);
        int required=1;
        for (int i=0;i<n;++i) {
            auto &p=next[i];
            if (!valid(points[i]) || !valid(normals[i]) || normals[i].length_squared()<1.e-12f) return false;
            p.rest=points[i];
            p.normal=normals[i].normalized();
            float sum=0;
            for (int j=i*stride;j<(i+1)*stride;++j) {
                const float w=weights[j];
                if (!std::isfinite(w) || w<0 || w>1) return false;
                if (w==0) continue;
                if (ids[j]<0 || ids[j]>=65536) return false;
                required=std::max(required,ids[j]+1);
                p.ids[p.count]=ids[j];
                p.weights[p.count++]=w;
                sum+=w;
            }
            if (sum<1.e-8f) return false;
            for (int j=0;j<p.count;++j) p.weights[j]/=sum;
        }
        clear_reference_skin();
        skin.swap(next);
        palette_size=required;
        return true;
    }
    // Matrices are current global pose * inverse bind. Entry 0 is the rigid rest frame.
    bool update_reference_pose(const Array &transforms, bool skinned) {
        const int needed=skinned ? palette_size : 1;
        if (skin.empty() || transforms.size()<needed) return false;
        palette.resize(needed);
        normal_palette.resize(needed);
        for (int i=0;i<needed;++i) {
            if (transforms[i].get_type()!=Variant::TRANSFORM3D) return false;
            const Transform3D t=transforms[i];
            if (!valid(t.origin) || !t.basis.is_finite() || std::abs(t.basis.determinant())<1.e-8f) return false;
            palette[i]=t;
            normal_palette[i]=t.basis.inverse().transposed();
        }
        reference_positions.resize(skin.size());
        reference_normals.resize(skin.size());
        auto *pos=reference_positions.ptrw();
        auto *norm=reference_normals.ptrw();
        cloth.distance_targets.resize(skin.size());
        for (size_t i=0;i<skin.size();++i) {
            const auto &p=skin[i];
            Vector3 x, n;
            if (skinned) {
                for (int j=0;j<p.count;++j) {
                    const int id=p.ids[j];
                    x+=palette[id].xform(p.rest)*p.weights[j];
                    n+=normal_palette[id].xform(p.normal)*p.weights[j];
                }
                if (n.length_squared()<1.e-12f) n=normal_palette[p.ids[0]].xform(p.normal);
            } else {
                x=palette[0].xform(p.rest);
                n=normal_palette[0].xform(p.normal);
            }
            pos[i]=x;
            norm[i]=n.normalized();
            cloth.distance_targets[i]=from_world(x);
        }
        return true;
    }
    bool set_reference_normals(const PackedVector3Array &values) { return profile.set_normals(values); }
    // Sparse reference pose limits in metres, relative to the current animated targets.
    // Plane xyz is the unit normal, w the signed minimum offset from the target.
    bool set_projection_limits(const PackedInt32Array &indices,const PackedFloat32Array &radii,const PackedVector4Array &planes) {
        if (!ready || indices.size()!=radii.size() || indices.size()!=planes.size() ||
                indices.size()>int(cloth.sim.current.size())) return false;
        std::vector<ProjectionLimit> next;
        next.reserve(indices.size());
        for (int j=0;j<indices.size();++j) {
            const int i=indices[j];
            const Vector4 p=planes[j];
            Vector3 n(p.x,p.y,p.z);
            if (i<0 || i>=int(cloth.sim.current.size()) || (j && i<=indices[j-1]) ||
                    !valid(n) || !n.is_normalized() || !std::isfinite(p.w) ||
                    !std::isfinite(radii[j]) || radii[j]<0) return false;
            const float strength=profile.active ? profile.radial_strength(i) : 1.f;
            if (!profile.min_enabled && strength<=0.f) continue;
            next.push_back({i,strength>0.f ? radii[j] : -1.f,n,min_slack_cm>=0.f ? -.01f*min_slack_cm : float(p.w),strength});
        }
        projection_limits.swap(next);
        return true;
    }
    // Finalize external contacts in solver order. Move history with the correction
    // so the next integration starts from the rendered pose without a new impulse.
    PackedByteArray read_particle_states() const {
        const auto &sim=cloth.sim;
        PackedByteArray result;
        result.resize(sim.inv_mass.size());
        auto *out=result.ptrw();
        for (size_t i=0;i<sim.inv_mass.size();++i)
            out[i]=sim.inv_mass[i]<=0 ? 0 : (i<sim.contacts_this_step.size() && sim.contacts_this_step[i] ? 2 : 1);
        return result;
    }

    PackedVector4Array read_reference_spheres() const {
        PackedVector4Array spheres;
        constraint_geometry(1,&spheres);
        return spheres;
    }
    PackedVector3Array read_constraint_lines(int mode) const {
        return constraint_geometry(mode,nullptr);
    }
    PackedVector3Array constraint_geometry(int mode,PackedVector4Array *spheres) const {
        PackedVector3Array out;
        if (!ready || previous_dt<=0 || mode<1 || mode>4) return out;
        const auto &sim=cloth.sim;
        auto line=[&](Vector3 a,Vector3 b) { out.push_back(a); out.push_back(b); };
        auto spring=[&](int a,int b) {
            if (sim.inv_mass[a] || sim.inv_mass[b]) line(to_world(sim.current[a]),to_world(sim.current[b]));
        };
        if (mode==3) {
            for (const auto &l:packed_constraints ? substeps.stretch_links() : sim.stretch)
                spring(l.a,l.b);
        } else if (mode==4) {
            if (profile.active) {
                for (const auto &q:profile.bend_quads()) {
                    for (float f:q.factors) if (std::abs(f)>1.e-12f) {
                        line(to_world(sim.current[q.ids[0]]),to_world(sim.current[q.ids[1]]));
                        break;
                    }
                }
            } else if (packed_constraints && enable_bend && bend_k>0) {
                for (const auto &q:cloth.bend_quads) spring(q[0],q[1]);
            } else {
                for (const auto &q:sim.bend) line(to_world(sim.current[q.ids[0]]),to_world(sim.current[q.ids[1]]));
            }
        } else {
            auto radius=[&](int i,float r) {
                Vector3 t=to_world(cloth.centres()[i]), p=to_world(sim.current[i]);
                if (spheres) {
                    if (r>0.f) spheres->push_back(Vector4(t.x,t.y,t.z,r));
                    return;
                }
                line(t,p);
                Vector3 axis=(p-t).normalized();
                if (axis.is_zero_approx()) axis=Vector3(1,0,0);
                Vector3 bound=t+axis*r;
                Vector3 tick=axis.cross(std::abs(axis.y)<.9f ? Vector3(0,1,0) : Vector3(1,0,0)).normalized()*.004f;
                line(bound-tick,bound+tick);
            };
            auto plane=[&](int i,Vector3 n,float minimum) {
                if (n.is_zero_approx()) return;
                n.normalize();
                Vector3 bound=to_world(cloth.centres()[i])+n*minimum;
                Vector3 tick=n.cross(std::abs(n.y)<.9f ? Vector3(0,1,0) : Vector3(1,0,0)).normalized()*.004f;
                line(bound,bound+n*.015f);
                line(bound-tick,bound+tick);
            };
            if (profile.active) {
                if (mode==1 && profile.active_reference_pose_count()) {
                    for (int i:profile.radial_indices()) radius(i,cloth.travel[i]/units);
                } else if (mode==2 && profile.min_enabled && !profile.limit_indices().empty()) {
                    std::vector<Vec> fallback;
                    const auto &normals=profile.reference_normals(cloth,fallback);
                    for (int i:profile.limit_indices()) plane(i,to_world(normals[i]),profile.minimum(i)/units);
                }
            } else {
                if (mode==2 && surface_min_enabled && sim.normals.size()==sim.current.size())
                    for (int i=0;i<int(sim.current.size());++i) if (sim.inv_mass[i])
                        plane(i,to_world(sim.normals[i]),-.01f*min_slack_cm);
                if (mode==1 && !rail && (packed_constraints || sim_mode==0))
                    for (int i:cloth.reference_pose_active) radius(i,cloth.travel[i]/units);
                for (const auto &d:sim.distance_springs) {
                    int i=d.ParticleIndex;
                    if (mode==1 && d.Stiffness>0 && d.MaxDistance>=0)
                        radius(i,d.MaxDistance/units);
                    if (mode==2 && d.NormalStiffness>0 && d.MinNormalDistance>=-5.f)
                        plane(i,to_world(sim.normals[i]),d.MinNormalDistance/units);
                }
            }
            for (const auto &l:projection_limits) if (sim.inv_mass[l.index]) {
                if (mode==1) { if (l.radius>=0.f) radius(l.index,l.radius); }
                else if (profile.min_enabled) plane(l.index,l.normal,l.minimum);
            }
        }
        return out;
    }

    bool contact_active(int i) const {
        const auto &sim=cloth.sim;
        return sim.inv_mass[i]>0 && (sim.collision_enabled.empty() || sim.collision_enabled[i]);
    }
    float contact_radius(int i) const {
        return contact_radii_m.empty() ? cloth.radius*.01f : contact_radii_m[i];
    }
    float contact_drag(float dt) const {
        return sliding_contacts || history_friction ? 1.f-std::pow(1.f-friction,dt*60.f) : 0.f;
    }
    Vector3 project_contact(const EzClothCollisionSet &set,int i,Vector3 p,float radius,float drag) {
        auto &sim=cloth.sim;
        if (!sliding_contacts && !history_friction && pinch_radius<0) return set.project_lod(p,radius,lod.level);
        Vector3 travel=to_world(sim.current[i]-sim.previous[i]);
        bool pinched;
        Vector3 projected=set.project_filtered(p,radius,lod.level,travel,drag,history_friction,pinch_radius,pinched);
        if (pinched && !pinched_mask[i]) {
            pinched_mask[i]=1;
            ++pinched_count;
            if (anti_pinch>0) {
                // A single bounded return towards the animated reference each step.
                Vector3 pull=(to_world(cloth.targets[i])-projected)*anti_pinch;
                Vector3 unused;
                projected=set.project_filtered(projected+pull.limit_length(std::max(radius,pinch_radius)),
                    radius,lod.level,unused,0,false,pinch_radius,pinched);
            }
        }
        if (projected!=p && (sliding_contacts || history_friction))
            sim.previous[i]=sim.current[i]-from_world(travel);
        return projected;
    }

    // Cook edge/triangle fans once. Sections share barycentric presets and
    // particle indices; coordinates and inverse masses remain live.
    struct VcpSection { int b,c; };
    struct VcpFan { int root,first,end,pattern; };
    struct VcpPattern { int count; float weights[3]; };
    static constexpr VcpPattern vcp_patterns[2]={{2,{.5f,.5f,0}},{3,{1.f/3,1.f/3,1.f/3}}};
    std::vector<VcpFan> vcp_fans;
    std::vector<VcpSection> vcp_sections;
    void cook_vcp() {
        vcp_fans.clear();
        vcp_sections.clear();
        if (samples==Samples::Off) return;
        auto cook=[&](int pattern,auto visit) {
            std::vector<int> cursor(cloth.sim.current.size(),0);
            visit([&](int a,int,int) { ++cursor[a]; });
            int start=int(vcp_sections.size());
            for (int a=0;a<int(cursor.size());++a) {
                const int n=cursor[a];
                if (!n) continue;
                cursor[a]=start;
                vcp_fans.push_back({a,start,start+n,pattern});
                start+=n;
            }
            vcp_sections.resize(start);
            visit([&](int a,int b,int c) { vcp_sections[cursor[a]++]={b,c}; });
        };
        if (sample_edges()) cook(0,[&](auto add) {
            for (const auto &e:cloth.edges) add(e.a,e.b,-1);
        });
        if (sample_centroids()) cook(1,[&](auto add) {
            const auto &t=cloth.tri_indices;
            for (size_t i=0;i<t.size();i+=3) add(t[i],t[i+1],t[i+2]);
        });
    }
    bool project_virtual(const EzClothCollisionSet &set,float dt) {
        if (!set.get_vcp_count(lod.level)) return false;
        auto &sim=cloth.sim;
        bool changed=false;
        const bool bounded=!virtual_contacts.empty();
        if (bounded) std::fill(virtual_contacts.begin(),virtual_contacts.end(),VirtualContact{});
        for (const auto &fan:vcp_fans) {
            const auto &pattern=vcp_patterns[fan.pattern];
            if (!sim.collision_enabled.empty() && !sim.collision_enabled[fan.root]) continue;
            for (int j=fan.first;j<fan.end;++j) {
                const auto &part=vcp_sections[j];
                const int ids[]={fan.root,part.b,part.c};
                float denom=0,radius=0;
                Vector3 center,travel;
                for (int k=0;k<pattern.count;++k) {
                    const int i=ids[k];
                    if (!sim.collision_enabled.empty() && !sim.collision_enabled[i]) { denom=0; break; }
                    const float w=pattern.weights[k];
                    denom+=w*w*sim.inv_mass[i];
                    center+=to_world(sim.current[i])*w;
                    travel+=to_world(sim.current[i]-sim.previous[i])*w;
                    radius+=contact_radius(i)*w;
                }
                if (denom<=0) continue;
                const Vector3 prior=travel;
                bool pinched;
                Vector3 push=set.project_filtered(center,radius,lod.level,travel,0,false,pinch_radius,pinched,true)-center;
                if (push.length_squared()<1.e-10f) continue;
                if (projection_speed>0) push=push.limit_length(projection_speed*dt);
                const Vec delta=from_world(push);
                const Vec dv=sliding_contacts || history_friction ? from_world(travel-prior) : Vec{};
                for (int k=0;k<pattern.count;++k) {
                    const int i=ids[k];
                    if (!sim.inv_mass[i]) continue;
                    if (bounded) {
                        if (sim.contacts_this_step[i]) continue;
                        auto &hit=virtual_contacts[i];
                        // Never amplify a penetration at a pinned edge. Keep
                        // inverse-mass sharing for lighter corrections.
                        const float w=std::min(1.f,pattern.weights[k]*sim.inv_mass[i]/denom);
                        const float depth2=push.length_squared()*w*w;
                        if (depth2>hit.depth2) hit={delta*w,dv*w,depth2};
                        continue;
                    }
                    const float share=pattern.weights[k]*sim.inv_mass[i]/denom;
                    sim.current[i]+=delta*share;
                    sim.previous[i]+=(delta-dv)*share;
                }
                ++virtual_hits;
                changed=true;
            }
        }
        if (bounded && changed) {
            changed=false;
            for (int i=0;i<int(virtual_contacts.size());++i) {
                const auto &hit=virtual_contacts[i];
                if (!hit.depth2) continue;
                sim.current[i]+=hit.delta;
                sim.previous[i]+=hit.delta-hit.dv;
                sim.mark_contact(i);
                changed=true;
            }
        }
        return changed;
    }

    bool project_particles(const EzClothCollisionSet &set,float drag) {
        auto &sim=cloth.sim;
        bool changed=false;
        for (int i=0;i<int(sim.current.size());++i) {
            if (!contact_active(i)) continue;
            const Vector3 p=to_world(sim.current[i]);
            const Vector3 d=project_contact(set,i,p,contact_radius(i),sim.contacts_this_step[i] ? 0.f : drag)-p;
            if (d==Vector3()) continue;
            sim.mark_contact(i);
            const Vec delta=from_world(d);
            sim.current[i]+=delta;
            sim.previous[i]+=delta;
            changed|=d.length_squared()>1.e-10f;
        }
        return changed;
    }
    PackedVector3Array finish_projection(const PackedVector3Array &positions,const PackedInt32Array &indices) {
        auto &sim=cloth.sim;
        if (!ready || previous_dt<=0 || indices.size()!=int(sim.current.size())) return {};
        const bool contacts=lod.level!=4 && collision_set.is_valid() && !collision_set->empty();
        if (contacts && !collision_set->ready()) return {};
        PackedVector3Array result;
        result.resize(indices.size());
        Vector3 *out=result.ptrw();
        for (int i=0;i<indices.size();++i) {
            int j=indices[i];
            if (j<0 || j>=positions.size() || !valid(positions[j])) return {};
            const Vector3 predicted=to_world(sim.current[i]);
            out[i]=sim.inv_mass[i] ? positions[j] : predicted;
            // Style constraints can flip a whole chain across a collider in one
            // frame. Limit only their correction, before hard limits and contacts.
            if (projection_speed>0 && sim.inv_mass[i])
                out[i]=predicted+(out[i]-predicted).limit_length(projection_speed*previous_dt);
        }
        for (const auto &limit:projection_limits) {
            int i=limit.index;
            if (!sim.inv_mass[i]) continue;
            Vector3 t=to_world(cloth.centres()[i]), d=out[i]-t;
            const Vector3 &n=limit.normal;
            if (!profile.min_enabled) {
                if (limit.radius>=0.f) out[i]=t+d.lerp(d.limit_length(limit.radius),limit.strength);
                continue;
            }
            d+=n*std::max(0.f,limit.minimum-float(d.dot(n)));
            if (limit.radius<0.f) { out[i]=t+d; continue; }
            const Vector3 bound=d.limit_length(limit.radius);
            d=limit.strength==1.f ? bound : d.lerp(bound,limit.strength);
            // Clearance takes precedence if the animated plane exceeds the range.
            out[i]=t+d+n*std::max(0.f,limit.minimum-float(d.dot(n)));
            if (!valid(out[i])) return {};
        }
        const float drag=contact_drag(previous_dt);
        for (int i=0;i<int(indices.size());++i) {
            if (!sim.inv_mass[i]) continue;
            // External constraints and range limits can undo the advance pass.
            // Resolve contacts before committing position and velocity history.
            if (contacts && (sim.collision_enabled.empty() || sim.collision_enabled[i])) {
                const float radius=contact_radii_m.empty() ? cloth.radius*.01f : contact_radii_m[i];
                const Vector3 before=out[i];
                // Friction is paid once, even when style projection reopens contact.
                out[i]=project_contact(*collision_set.ptr(),i,out[i],radius,sim.contacts_this_step[i] ? 0.f : drag);
                if (before!=out[i]) sim.mark_contact(i);
            }
            Vec target=from_world(out[i]);
            sim.previous[i]+=target-sim.current[i];
            sim.current[i]=target;
        }
        rest.wake();
        return result;
    }
    int get_soft_body_version() const { return 1; }
    void set_region_separation_enabled(bool enabled) {
        separation_enabled=enabled;
        if (!enabled) std::fill(region_shifts.begin(),region_shifts.end(),Vector3());
    }
    Vector3 get_region_shift(int region) const {
        return ready && region>=0 && region<int(region_shifts.size()) ? region_shifts[region] : Vector3();
    }
    Dictionary get_soft_body_stats() const {
        Dictionary d;
        const auto &sim=cloth.sim;
        d["mask"]=ready ? soft_mask : 0;
        d["regions"]=sim.volume.count();
        d["volumeError"]=sim.volume.max_error();
        d["maxStrain"]=sim.curve.max_strain;
        return d;
    }
    bool set_standard_rest_scale(float scale) { rest.wake(); return ready && cloth.sim.set_standard_rest_scale(scale); }
    float get_standard_rest_scale() const { return cloth.sim.standard_rest_scale(); }
    float get_slow_motion_factor() const { return slow_motion_factor; }
    void set_slow_motion_factor(float value) {
        if (!std::isfinite(value) || value<.05f || value>2.f || value==slow_motion_factor) return;
        slow_motion_factor=value;
        rest.wake();
    }
    bool set_mass_scale(float scale) { rest.wake(); return ready && cloth.sim.set_mass_scale(scale); }
    Vector3 get_wind() const { return wind; }
    bool set_wind(Vector3 value) {
        if (!valid(value)) return false;
        if (wind!=value) { wind=value; rest.wake(); }
        return true;
    }
    float get_wind_scale() const { return wind_scale; }
    void set_wind_scale(float value) {
        if (!std::isfinite(value) || value<0 || value>100 || wind_scale==value) return;
        wind_scale=value;
        rest.wake();
    }
    bool movable_particle(int i) const {
        return ready && i>=0 && i<int(cloth.sim.inv_mass.size()) && cloth.sim.inv_mass[i]>0;
    }
    bool apply_local_force(int i,Vector3 force) {
        if (!movable_particle(i) || !valid(force)) return false;
        auto &inputs=cloth.sim.local_forces;
        for (auto &f:inputs) if (f.index==i) {
            Vec sum=f.force+from_world(force);
            if (!valid(to_world(sum))) return false;
            f.force=sum;
            return true;
        }
        inputs.push_back({i,from_world(force)});
        return true;
    }
    // Packed rows: endpoint A, endpoint B, maximum separation (m), stiffness.
    bool set_stitches(const PackedFloat32Array &rows) {
        if (!ready || rows.size()%4) return false;
        std::vector<Stitch> next;
        next.reserve(rows.size()/4);
        const auto count=cloth.sim.current.size();
        for (int64_t i=0;i<rows.size();i+=4) {
            const float a=rows[i], b=rows[i+1], limit=rows[i+2]*units, k=rows[i+3];
            if (!(a>=0 && a<count && b>=0 && b<count && a!=b &&
                  a==std::floor(a) && b==std::floor(b) && std::isfinite(limit) &&
                  limit>=0 && k>=0 && k<=1)) return false;
            next.push_back({int(a),int(b),limit,k});
        }
        stitches.swap(next);
        return true;
    }
    // Advance parent before child in the same world space.
    bool bind_parent_fixed_points(const Ref<EzClothSolver> &parent, const PackedInt32Array &children,
                                  const PackedInt32Array &sources) {
        if (!ready || parent.is_null() || !parent->ready || children.is_empty() ||
            children.size()!=sources.size() || children.size()>int64_t(cloth.sim.current.size())) return false;
        for (auto *p=parent.ptr();p;p=p->pin_parent()) if (p==this) return false;
        std::vector<ParentPin> pins;
        pins.reserve(children.size());
        std::vector<uint8_t> used(cloth.sim.current.size());
        for (int i=0;i<children.size();++i) {
            int c=children[i], s=sources[i];
            if (c<0 || size_t(c)>=used.size() || used[c] || cloth.sim.inv_mass[c]!=0 ||
                s<0 || size_t(s)>=parent->cloth.sim.current.size()) return false;
            used[c]=1;
            pins.push_back({c,s});
        }
        parent_pins.swap(pins);
        parent_id=parent->get_instance_id();
        parent_revision=parent->topology_revision;
        return true;
    }
    void clear_parent_fixed_points() {
        parent_pins.clear();
        parent_id=parent_revision=0;
    }
    bool set_dynamic_attachment(int i,Vector3 target,float strength) {
        if (!movable_particle(i) || !valid(target) || !std::isfinite(strength) || strength<0 || strength>1) return false;
        auto &inputs=cloth.sim.dynamic_attachments;
        for (auto &a:inputs) if (a.index==i) {
            a.target=from_world(target);
            a.strength=strength;
            return true;
        }
        inputs.push_back({i,from_world(target),strength});
        return true;
    }
    bool remove_dynamic_attachment(int i) {
        auto &inputs=cloth.sim.dynamic_attachments;
        for (auto it=inputs.begin();it!=inputs.end();++it) if (it->index==i) {
            inputs.erase(it);
            return true;
        }
        return false;
    }
    void clear_dynamic_attachments() { cloth.sim.dynamic_attachments.clear(); }
    float get_particle_mass(int index) const { return ready ? cloth.sim.particle_mass(index) : 0.f; }
    bool configure(const PackedVector3Array &vertices, const PackedInt32Array &indices,
                   const PackedFloat32Array &alpha, const Dictionary &settings) {
        ++topology_revision;
        clear_parent_fixed_points();
        ready=false;
        clear_reference_skin();
        elapsed=0;
        wind=Vector3();
        const Variant scale=settings.get("windScale",settings.get("wind_scale",1.f));
        if (scale.get_type()!=Variant::FLOAT && scale.get_type()!=Variant::INT) return false;
        wind_scale=float(scale);
        if (!std::isfinite(wind_scale) || wind_scale<0 || wind_scale>100) return false;
        stitches.clear();
        contact_radii_m.clear();
        projection_limits.clear();
        region_pairs.clear();
        region_shifts.clear();
        separation_enabled=true;
        attachments.clear();
        faces.clear();
        display_count=0;
        render_count=transfer_ns=skin_ns=0;
        if (vertices.size()<3 || vertices.size()>65535 || alpha.size()!=vertices.size() ||
            indices.is_empty() || indices.size()%3 || indices.size()>vertices.size()*12) return false;
        units=bool(settings.get("sourceMotion",false)) && settings.has("constraintProfile") ? 1.f : 100.f;
        cloth=ez::Surface{};
        auto &sim=cloth.sim;
        float mass=option(settings,"particleMass",15,.001f,10000);
        if (settings.has("collisionRadiiCm")) {
            if (settings["collisionRadiiCm"].get_type()!=Variant::PACKED_FLOAT32_ARRAY) return false;
            const PackedFloat32Array radii=settings["collisionRadiiCm"];
            if (radii.size()!=vertices.size()) return false;
            contact_radii_m.reserve(radii.size());
            for (int i=0; i<radii.size(); ++i) {
                if (!std::isfinite(radii[i]) || radii[i]<0 || radii[i]>100) return false;
                contact_radii_m.push_back(radii[i]*.01f);
            }
        }
        // An explicitly authored zero-radius sphere can still be a soft constraint.
        const bool independent_pins=settings.get("independentPins",false);
        float travel=option(settings,"maxTravelCm",45,0,10000);
        PackedFloat32Array ranges=settings.get("travelCm",PackedFloat32Array());
        if (!ranges.is_empty() && ranges.size()!=vertices.size()) return false;
        float fixed=option(settings,"fixedVertexAlpha",10,0,255)/255;
        for (int i=0;i<vertices.size();++i) {
            float w=alpha[i];
            if (!valid(vertices[i]) || !std::isfinite(w) || w<0 || w>1) return false;
            float range=ranges.is_empty() ? w*travel : ranges[i];
            if (!std::isfinite(range) || range<0 || range>10000) return false;
            if (w<=fixed || (!independent_pins && range==0)) w=0;
            cloth.weights.push_back(w);
            cloth.travel.push_back(w>0 ? range : 0);
            sim.current.push_back(cm(vertices[i]));
            sim.inv_mass.push_back(w>0 ? 1/mass : 0.f);
        }
        profile=ez::ConstraintProfile{};
        profile.min_enabled=settings.get("enableMinNormal",true);
        // Unprofiled sheets use the winding of their animated target triangles.
        min_slack_cm=settings.has("minNormalSlackCm") ? option(settings,"minNormalSlackCm",0.f,0.f,10.f) : -1.f;
        surface_min_enabled=!settings.has("constraintProfile") && min_slack_cm>=0.f && profile.min_enabled;
        projection=ez::SurfaceProjection{};
        substeps=ez::PackedSubsteps{};
        transfer_motion.clear();
        previous_dt=0;
        slow_motion_factor=option(settings,"slowMotionFactor",option(settings,"slow_motion_factor",1.f,.05f,2.f),.05f,2.f);
        last_advance_ns=0;
        last.clear();
        rail=int(option(settings,"railWidth",0,0,16));
        if (rail && vertices.size()%rail) return false;
        packed_constraints=bool(settings.get("packedConstraints",false)) && !settings.has("constraintProfile");
        // Build topology once. The constraints can come from a mesh or a supplied graph.
        if (!configure_soft(settings)) return false;
        if (!cloth.topology(indices.ptr(),int(indices.size()),0,0,0,independent_pins)) return false;
        if (soft_mask & 4) {
            const Dictionary data=settings["softBody"];
            const Dictionary d=data["volume"];
            // Topology is cooked in cm. Source-motion profiles subsequently
            // solve in metres, so rest volume and correction limits must match.
            std::vector<Vec> metric_rest;
            if (units==1.f) {
                metric_rest.reserve(vertices.size());
                for (int i=0;i<vertices.size();++i) metric_rest.push_back(from_world(vertices[i]));
            }
            if (!cloth.sim.volume.build(units==1.f ? metric_rest : cloth.rest_pos,cloth.tri_indices,
                    float(d.get("depthM",.03f))*units,String(d.get("boundary","closed"))=="back")) return false;
            if (!configure_pairs(d)) return false;
        }
        if (!prepare_constraints(settings)) return false;
        if (settings.has("constraintProfile")) {
            if (settings["constraintProfile"].get_type()!=Variant::DICTIONARY || steps!=1) return false;
            Dictionary data=settings["constraintProfile"];
            if (!data.has("links") && !data.has("tethers") && !data.has("quads") && !data.has("normalCm") && !data.has("minNormalCm")) return false;
            if (!profile.configure(cloth,data,indices,units,reference_pose_off,enable_bend)) return false;
            if (profile.min_only && min_slack_cm>=0.f) profile.set_min_slack(min_slack_cm);
            profile.limit_reference_pose_travel=enable_reference_pose;
            if (bool(data.get("transferMotion",false))) {
                transfer_motion=data.get("motion",PackedFloat32Array());
                if (transfer_motion.size()!=11) return false;
                for (int i=0;i<11;++i) if (!std::isfinite(transfer_motion[i])) return false;
                for (int j:{1,6}) {
                    const auto *v=transfer_motion.ptr()+j;
                    if (v[1]<0 || v[2]<v[1] || v[3]<0 || v[3]>1 || v[4]<0 || v[4]>1) return false;
                }
            }
            sim.prepare(cloth.radius*(units*.01f),friction);
        }
        if (cloth.sim.curve.enabled && cloth.sim.standard.empty()) return false;
        if (!EzClothCollisionSet::from_settings(settings,collision_set)) return false;
        baseline=settings.duplicate(true);
        overrides=Dictionary();
        passes=1;
        lod=ez::LodContacts{};
        lod.indices.assign(indices.ptr(),indices.ptr()+indices.size());
        ready=true;
        return true;
    }

    bool update_settings(const Dictionary &settings) {
        // Authored graphs contain their own weights and require configure() to replace.
        if (!ready || !cloth.sim.sleeping.empty() || profile.active || settings.has("constraintProfile")) return false;
        if (settings.get("softBody",Variant())!=baseline.get("softBody",Variant())) return false;
        if (bool(settings.get("packedConstraints",packed_constraints))!=packed_constraints) return false;
        Ref<EzClothCollisionSet> next=collision_set;
        if (settings.has("colliders") && !EzClothCollisionSet::from_settings(settings,next)) return false;
        if (!prepare_constraints(settings)) return false;
        collision_set=next;
        baseline=settings.duplicate(true);
        if (!overrides.is_empty()) {
            Dictionary saved=overrides;
            overrides=Dictionary();
            return set_lod_settings(saved);
        }
        return true;
    }

private:
    bool prepare_constraints(const Dictionary &settings) {
        auto &sim=cloth.sim;
        if (!iteration_option(settings,"standardIterations",sim.standard_iterations) ||
            !iteration_option(settings,"volumeIterations",sim.volume_iterations) ||
            !pass_option(settings,"stretchIterations",sim.stretch_iterations) ||
            !pass_option(settings,"bendIterations",sim.bend_iterations) ||
            !pass_option(settings,"distanceIterations",sim.distance_iterations)) return false;
        // Sample once when building mesh constraints, before the solver packs its batches.
        // Authored profiles and packed fold links have separate coefficient formats.
        const bool graded=settings.has("springDepth");
        PackedFloat32Array depth, standard_scale, stretch_scale, bend_scale;
        if (graded) {
            if (packed_constraints || settings.has("constraintProfile")) return false;
            auto read_unit=[&](const char *key,PackedFloat32Array &out) {
                if (!settings.has(key)) return true;
                if (settings[key].get_type()!=Variant::PACKED_FLOAT32_ARRAY) return false;
                out=settings[key];
                for (int64_t i=0;i<out.size();++i)
                    if (!std::isfinite(out[i]) || out[i]<0.f || out[i]>1.f) return false;
                return true;
            };
            if (!read_unit("springDepth",depth) || depth.size()!=int64_t(sim.current.size()) ||
                !read_unit("standardScaleSamples",standard_scale) ||
                !read_unit("stretchScaleSamples",stretch_scale) ||
                !read_unit("bendScaleSamples",bend_scale)) return false;
        } else if (settings.has("standardScaleSamples") || settings.has("stretchScaleSamples") ||
                   settings.has("bendScaleSamples")) return false;
        for (const char *key:{"virtualCollisionMode","collisionFrictionMode","collisionOrder"})
            if (settings.has(key) && settings[key].get_type()!=Variant::STRING) return false;
        if (settings.has("pinchDetection") && settings["pinchDetection"].get_type()!=Variant::BOOL) return false;
        auto valid_range=[&](const char *key,float high) {
            const Variant value=settings.get(key,0.f);
            if (value.get_type()!=Variant::FLOAT && value.get_type()!=Variant::INT) return false;
            const float v=value;
            return std::isfinite(v) && v>=0 && v<=high;
        };
        if (!valid_range("pinchRadius",.1f) || !valid_range("antiPinchStiffness",1.f)) return false;
        const String mode=settings.get("virtualCollisionMode","off");
        const String response=settings.get("collisionFrictionMode","legacy");
        const String order=settings.get("collisionOrder","post");
        if ((mode!="off" && mode!="edge" && mode!="centroid" && mode!="triangle") ||
            (response!="legacy" && response!="history") || (order!="post" && order!="pre_post")) return false;
        samples=mode=="triangle" ? Samples::Triangle : mode=="centroid" ? Samples::Centroid :
            mode=="edge" ? Samples::Edge : Samples::Off;
        history_friction=response=="history";
        pre_contacts=order=="pre_post";
        pinch_radius=bool(settings.get("pinchDetection",false)) ? option(settings,"pinchRadius",.005f,0,.1f) : -1.f;
        anti_pinch=option(settings,"antiPinchStiffness",0);
        pinched_mask.assign(pinch_radius>=0 ? sim.current.size() : 0,0);
        virtual_contacts.clear();
        if (samples!=Samples::Off && bool(settings.get("boundedVirtualContacts",false)))
            virtual_contacts.resize(sim.current.size());
        cook_vcp();
        contact_iterations=int(option(settings,"contactIterations",1,1,16));
        virtual_hits=pinched_count=0;
        rest.wake();
        partial_sleep=packed_constraints && bool(settings.get("partialSleep",true));
        apply_tuning_options(settings);
        const auto mask_key=ez::pose_mask_key(settings);
        if (settings.has(mask_key)) {
            PackedFloat32Array dmask=settings.get(mask_key,PackedFloat32Array());
            const int n=int(cloth.sim.current.size());
            if (!dmask.is_empty()) {
                if (dmask.size()!=n) return false;
                cloth.reference_pose_mask.assign(n, 1.f);
                for (int i=0;i<n;++i) {
                    if (!std::isfinite(dmask[i]) || dmask[i]<0.f) return false;
                    cloth.reference_pose_mask[i]=dmask[i];
                }
            } else {
                cloth.reference_pose_mask.clear();
            }
            if (!bend_scale.is_empty()) sim.bend.erase(std::remove_if(sim.bend.begin(),sim.bend.end(),[](const auto &h) {
                for (float k:h.factors) if (k!=0.f) return false;
                return true;
            }),sim.bend.end());
        }
        if (reference_pose_off && !settings.has("constraintProfile")) cloth.reference_pose_mask.assign(sim.current.size(),0.f);
        else if (!settings.has(mask_key)) cloth.reference_pose_mask.clear();
        cloth.weighted_travel=settings.get("weightedTravel",false);
        if (cloth.weighted_travel) {
            if (packed_constraints || cloth.reference_pose_mask.size()!=sim.current.size()) return false;
            for (float k:cloth.reference_pose_mask) if (k>1.f) return false;
        }
        if (settings.has("collisionMask")) {
            // 런타임 그래프 변경 시 충돌 활성 마스크를 즉시 갱신하고 prepare()에서 collidable 목록을 재구축한다.
            PackedFloat32Array cmask=settings.get("collisionMask",PackedFloat32Array());
            const int n=int(cloth.sim.current.size());
            if (!cmask.is_empty()) {
                if (cmask.size()!=n) return false;
                cloth.sim.collision_enabled.assign(n, 1);
                for (int i=0;i<n;++i) {
                    if (!std::isfinite(cmask[i]) || cmask[i]<0.f) return false;
                    cloth.sim.collision_enabled[i]=cmask[i]>=0.5f ? 1 : 0;
                }
            } else {
                cloth.sim.collision_enabled.clear();
            }
        }
        if (settings.has("constraintProfile")) return true;
        cloth.rebuild_springs(enable_standard ? standard_k : 0.f,
                              stretch ? stretch_k : 0.f,
                              enable_bend ? bend_k : 0.f,
                              enable_reference_pose, reference_pose_k, reference_pose_max_cm,
                              reference_pose_normal_k, reference_pose_min_normal_cm, reference_pose_max_normal_cm);
        if (graded) {
            auto sample=[](const PackedFloat32Array &values,float t) {
                const int64_t last=values.size()-1;
                const double x=double(t)*last;
                const int64_t i=int64_t(x);
                if (i>=last) return values[last];
                return values[i]+float(x-i)*(values[i+1]-values[i]);
            };
            if (!standard_scale.is_empty()) for (auto &edge:sim.standard)
                edge.stiffness *= sample(standard_scale,0.5f*(depth[edge.a]+depth[edge.b]));
            if (!stretch_scale.is_empty()) for (auto &tether:sim.stretch)
                tether.stiffness *= sample(stretch_scale,depth[tether.b]);
            if (!bend_scale.is_empty()) for (auto &hinge:sim.bend) {
                const auto &v=hinge.ids;
                const float t=0.25f*(depth[v[0]]+depth[v[1]]+depth[v[2]]+depth[v[3]]);
                const float scale=sample(bend_scale,t);
                for (float &k:hinge.factors) k *= scale;
            }
        }
        if (packed_constraints) {
            if (!ez::pack_fold_links(sim,bend_k)) return false;
            std::vector<ez::Link> tethers;
            tethers.swap(sim.stretch);
            sim.prepare(cloth.radius,friction);
            if (!rail) projection.prepare(cloth,settings.get("sparseStretch",false));
            substeps.prepare(sim,std::move(tethers),width);
        } else {
            sim.prepare(cloth.radius,friction);
        }
        return true;
    }

public:
    // Render vertices stay in their own skinned rest frame. Transfer the
    // simulated displacement, preserving pinned vertices and travel limits.
    bool bind_render(const PackedInt32Array &ids, const PackedFloat32Array &weights,
                     const PackedFloat32Array &travel_cm) {
        if (!ready || travel_cm.is_empty() || travel_cm.size()>65535 || ids.size()%travel_cm.size() ||
            weights.size()!=ids.size()) return false;
        const int stride=int(ids.size()/travel_cm.size());
        if (stride<1 || stride>9) return false;
        std::vector<Attachment> next;
        for (int64_t i=0;i<travel_cm.size();++i) {
            float radius=travel_cm[i];
            if (!std::isfinite(radius) || radius<0 || radius>10000) return false;
            Attachment link{};
            link.vertex=int(i);
            link.radius=radius;
            float sum=0;
            for (int j=0;j<stride;++j) {
                int k=ids[stride*i+j];
                float w=weights[stride*i+j];
                if (k<0 || size_t(k)>=cloth.targets.size() || !std::isfinite(w) || w<0 || w>1) return false;
                if (w>0) {
                    link.ids[link.count]=k;
                    link.weight[link.count++]=w;
                }
                sum+=w;
            }
            if (std::abs(sum-1)>1.e-5f) return false;
            if (radius>0) next.push_back(link);
        }
        if (next.empty()) return false;
        faces.clear();
        display_count=0;
        attachments.swap(next);
        render_count=travel_cm.size();
        return true;
    }

    // Each display point is bound in the local frames of up to eight
    // triangles. The fourth coefficient is its signed height in metres.
    bool bind_triangles(const PackedFloat32Array &rows, int count) {
        if (!ready || !profile.active || units!=1 || count<=0 || count>render_count ||
            rows.is_empty() || rows.size()%8 || rows.size()>count*64) return false;
        std::vector<Face> next;
        std::vector<bool> seen(render_count);
        int prev=-1, index=-1;
        float sum=0;
        for (int i=0;i<rows.size();i+=8) {
            for (int j=0;j<8;++j) {
                float x=rows[i+j];
                if (!std::isfinite(x) || std::abs(x)>1.e6f) return false;
                if (j<4 && (x<0 || x!=int(x) || x>=(j ? int(cloth.targets.size()) : render_count))) return false;
            }
            int id=int(rows[i]);
            if (id!=prev) {
                if (seen[id] || (prev>=0 && std::abs(sum-1)>1.e-4f)) return false;
                prev=id;
                seen[id]=true;
                ++index;
                sum=0;
            }
            sum+=rows[i+4]+rows[i+5]+rows[i+6];
            next.push_back({id,index,int(rows[i+1]),int(rows[i+2]),int(rows[i+3]),
                            rows[i+4],rows[i+5],rows[i+6],rows[i+7]});
        }
        if (index+1!=count || std::abs(sum-1)>1.e-4f) return false;
        faces.swap(next);
        display_count=count;
        return true;
    }

    // Project the animated-to-simulated displacement from the original
    // Z-up rig into the skinned, retargeted Y-up Godot character.
    PackedVector3Array transfer_clip(const PackedVector3Array &skin, const PackedVector3Array &animated) {
        if (!ready || !previous_dt || !profile.active || units!=1 || !render_count ||
            skin.size()!=render_count || animated.size()!=display_count) return {};
        const auto start=std::chrono::steady_clock::now();
        PackedVector3Array result=skin;
        Vector3 *out=result.ptrw();
        const auto &x=cloth.sim.current;
        auto apply=[&](int i,Vector3 v) { out[i]+=Vector3(v.x,v.z,-v.y); };
        if (faces.empty()) {
            for (const auto &a:attachments) {
                Vec shift{};
                for (int k=0;k<a.count;++k) {
                    int j=a.ids[k];
                    shift+=(x[j]-cloth.targets[j])*a.weight[k];
                }
                apply(a.vertex,to_world(shift));
            }
        } else {
            const auto *base=animated.ptr();
            Vector3 v;
            int prev=-1;
            for (const Face &f:faces) {
                if (f.vertex!=prev) {
                    if (prev>=0) apply(prev,v);
                    prev=f.vertex;
                    if (!valid(base[f.index])) return {};
                    v=-base[f.index];
                }
                Vector3 a=to_world(x[f.a]), b=to_world(x[f.b]), c=to_world(x[f.c]);
                v+=a*f.u+b*f.v+c*f.w+(b-a).cross(c-a).normalized()*f.height;
            }
            apply(prev,v);
        }
        transfer_ns+=std::chrono::duration_cast<std::chrono::nanoseconds>(
            std::chrono::steady_clock::now()-start).count();
        return result;
    }

    // Additional skinning belongs to proxy preparation, outside read_ns().
    PackedVector3Array skin_proxy(const PackedVector3Array &vertices, const PackedInt32Array &joints,
                                  const PackedFloat32Array &weights, const Array &transforms) {
        if (!ready || !render_count || vertices.size()!=int64_t(cloth.targets.size()) ||
            joints.size()!=vertices.size()*4 || weights.size()!=joints.size()) return {};
        const auto start=std::chrono::steady_clock::now();
        palette.resize(transforms.size());
        for (int i=0;i<transforms.size();++i) {
            const Variant &entry=transforms[i];
            if (entry.get_type()!=Variant::TRANSFORM3D) return {};
            palette[i]=static_cast<Transform3D>(entry);
        }
        PackedVector3Array goals;
        goals.resize(vertices.size());
        auto *out=goals.ptrw();
        const auto *v=vertices.ptr();
        const auto *idx=joints.ptr();
        const auto *w=weights.ptr();
        for (size_t i=0;i<cloth.targets.size();++i) {
            Vector3 p;
            double sum=0;
            for (size_t j=i*4;j<i*4+4;++j) {
                if (w[j]==0) continue;
                if (!std::isfinite(w[j]) || w[j]<0 || size_t(idx[j])>=palette.size()) return {};
                p+=palette[idx[j]].xform(v[i])*w[j];
                sum+=w[j];
            }
            if (sum<=0 || !p.is_finite()) return {};
            out[i]=p/real_t(sum);
        }
        skin_ns+=std::chrono::duration_cast<std::chrono::nanoseconds>(
            std::chrono::steady_clock::now()-start).count();
        return goals;
    }

    int64_t read_skin_ns() {
        auto ns=skin_ns;
        skin_ns=0;
        return ns;
    }


    int64_t read_transfer_ns() {
        auto ns=transfer_ns;
        transfer_ns=0;
        return ns;
    }

    PackedVector3Array transfer(const PackedVector3Array &skin) {
        if (!ready || units!=100 || !render_count || skin.size()!=render_count || !previous_dt) return {};
        const auto start=std::chrono::steady_clock::now();
        PackedVector3Array result=skin;
        auto *out=result.ptrw();
        auto &offset=cloth.offsets;
        for (size_t i=0;i<offset.size();++i) offset[i]=cloth.sim.current[i]-cloth.targets[i];
        for (const auto &a:attachments) {
            Vec d=offset[a.ids[0]]*a.weight[0];
            for (int k=1;k<a.count;++k) d+=offset[a.ids[k]]*a.weight[k];
            float sq=ez::dot(d,d);
            if (sq>a.radius*a.radius) d=d*(a.radius/std::sqrt(sq));
            out[a.vertex]+=metres(d);
        }
        transfer_ns+=std::chrono::duration_cast<std::chrono::nanoseconds>(
            std::chrono::steady_clock::now()-start).count();
        return result;
    }


    // Return all substeps since the previous read, including catch-up frames.
    int64_t read_last_advance_ns() const { return last_advance_ns; }
    int64_t read_ns() { auto result=elapsed; elapsed=0; return result; }

    Dictionary read_spring_counts() const {
        Dictionary out;
        out["standard"] = cloth.sim.active_standard_count();
        out["stretch"] = cloth.sim.active_stretch_count();
        out["bend"] = profile.active ? profile.active_quad_count() : cloth.sim.active_bend_count();
        out["stitch"] = int(stitches.size());
        out["projection_limits"] = int(projection_limits.size());
        out["virtual_points"] = int(vcp_sections.size());
        out["virtual_fans"] = int(vcp_fans.size());
        out["reference_pose"] = profile.active ? profile.active_reference_pose_count() : (enable_reference_pose ? cloth.sim.active_reference_pose_count() : static_cast<int>(cloth.reference_pose_active.size()));
        out["distance"] = out["reference_pose"];
        out["distance_spring"] = out["distance"];
        if (profile.active && profile.min_only) out["min_normal"] = profile.active_min_normal_count();
        out["layered"] = cloth.sim.active_layered_count();
        out["movable"] = cloth.sim.movable_count();
        out["collidable"] = cloth.sim.active_collidable_count();
        return out;
    }

    // External references are read-only. A reverse priority requires binding
    // the opposite sheet, never silently reversing the normal or its owner.
    bool pressure_options(const Dictionary &opts, bool &sleep) const {
        for (const char *key:{"priority","reference_priority","direction","mode"})
            if (opts.has(key) && opts[key].get_type()!=Variant::INT) return false;
        const int64_t mode=opts.get("mode",0);
        sleep=mode==1;
        return (mode==0 || mode==1) && int64_t(opts.get("direction",0))==0 &&
            int64_t(opts.get("reference_priority",0)) < int64_t(opts.get("priority",1)) &&
            (!sleep || (!packed_constraints && !profile.active && !rail));
    }

    void refresh_pressure(bool sleep) {
        auto &sim=cloth.sim;
        const bool mass_change=sleep || !sim.sleeping.empty();
        sim.refresh_layer_pressure(sleep);
        if (mass_change) for (auto &e:cloth.edges) {
            const float a=sim.inv_mass[e.a], b=sim.inv_mass[e.b];
            e.share=a+b>0.f ? a/(a+b) : 0.f;
        }
        sim.layered_stats.external_count=int(sim.external_layered.size());
        rest.wake();
    }

    Dictionary read_layered_state() const {
        const auto &sim=cloth.sim;
        PackedByteArray sleeping;
        PackedInt32Array counts;
        sleeping.resize(sim.current.size());
        sleeping.fill(0);
        counts.resize(sim.current.size());
        counts.fill(0);
        for (int i:sim.sleeping) sleeping.set(i,1);
        int32_t *dst=counts.ptrw();
        for (const auto &l:sim.external_layered) ++dst[l.outer];
        Dictionary out;
        out["sleeping"]=sleeping;
        out["link_counts"]=counts;
        out["active_count"]=sim.movable_count();
        return out;
    }

    bool remove_layered_vertices(const PackedInt32Array &ids) {
        if (!ready) return false;
        auto &sim=cloth.sim;
        std::vector<uint8_t> gone(sim.external_ref_pos.size(),0);
        for (int i=0;i<ids.size();++i) {
            if (ids[i]<0 || size_t(ids[i])>=gone.size()) return false;
            gone[ids[i]]=1;
        }
        auto &links=sim.external_layered;
        auto end=std::remove_if(links.begin(),links.end(),[&](const auto &l){
            for (int j:l.inner) if (size_t(j)<gone.size() && gone[j]) return true;
            return false;
        });
        if (end!=links.end()) {
            links.erase(end,links.end());
            refresh_pressure(sim.layer_sleep_mode);
        }
        return true;
    }

    // 내부 단위(units==1: m, units==100: cm)에 맞춰 외부 LayeredSpring 링크를 자동 생성한다.
    int bind_layered_external(const PackedVector3Array &inner_rest, const PackedInt32Array &inner_triangles,
                              const Dictionary &options) {
        if (!ready || inner_rest.size() < 3 || inner_triangles.size() < 3 || inner_triangles.size() % 3 != 0) {
            return 0;
        }
        bool sleep=false;
        if (!pressure_options(options,sleep)) return 0;
        const float cm_scale = units * 0.01f;
        std::vector<Vec> inner_u;
        inner_u.reserve(inner_rest.size());
        for (int i = 0; i < inner_rest.size(); ++i) {
            if (!valid(inner_rest[i])) return 0;
            inner_u.push_back(from_world(inner_rest[i]));
        }
        ez::LayeredBindOptions opt;
        opt.min_gap = option(options, "minGapCm", 0.6f, 0.f, 100.f) * cm_scale;
        opt.min_gap_floor = option(options, "minGapFloorCm", 0.25f, 0.f, 100.f) * cm_scale;
        opt.max_gap = option(options, "maxGapCm", -1.f, -1.f, 1000.f);
        if (opt.max_gap > 0.f) opt.max_gap *= cm_scale;
        opt.rest_gap_ratio = option(options, "restGapRatio", 0.65f, 0.f, 1.f);
        opt.max_bind_dist = option(options, "maxBindDistCm", 18.f, 0.1f, 1000.f) * cm_scale;
        opt.stiffness = option(options, "stiffness", 0.90f, 0.f, 1.f);
        opt.max_stiffness = option(options, "maxGapStiffness", 0.25f, 0.f, 1.f);
        opt.clamp_to_rest_gap = bool(options.get("clampToRestGap", true));
        opt.inner_vertex_offset = std::max(0, int(option(options, "innerVertexOffset", 0.f, 0.f, 1.e6f)));
        if (options.has("outwardHint")) {
            Variant hv = options["outwardHint"];
            if (hv.get_type() == Variant::VECTOR3) {
                Vector3 h = hv;
                if (h.is_finite()) opt.outward_hint = {h.x, h.y, h.z};
            }
        }
        const bool append = bool(options.get("append", false));
        auto &sim = cloth.sim;
        std::vector<Vec> outer_u;
        if (append && !sim.external_layered.empty() && sleep!=sim.layer_sleep_mode) return 0;
        const auto &src_outer = cloth.rest_pos.empty() ? sim.current : cloth.rest_pos;
        outer_u.reserve(src_outer.size());
        for (const Vec &p : src_outer) outer_u.push_back(p * cm_scale);
        auto links = ez::build_external_layered_links(
            outer_u, sim.layer_mass.empty() ? sim.inv_mass : sim.layer_mass, inner_u, inner_triangles.ptr(), int(inner_triangles.size()), opt);
        if (!append) {
            sim.external_layered.clear();
            if (opt.inner_vertex_offset == 0) sim.external_ref_pos.clear();
        }
        const size_t needed = size_t(opt.inner_vertex_offset) + inner_u.size();
        if (sim.external_ref_pos.size() < needed) sim.external_ref_pos.resize(needed);
        for (size_t i = 0; i < inner_u.size(); ++i) {
            sim.external_ref_pos[size_t(opt.inner_vertex_offset) + i] = inner_u[i];
        }
        sim.external_layered.insert(sim.external_layered.end(), links.begin(), links.end());
        refresh_pressure(sleep);
        return static_cast<int>(links.size());
    }

    // [outer, i0, i1, i2, u, v, w, normal_sign, min_gap_cm, max_gap_cm, stiffness, max_gap_stiffness]
    bool set_layered_external_links(const PackedFloat32Array &links) {
        return set_layered_pressure(links,Dictionary());
    }

    bool set_layered_pressure(const PackedFloat32Array &links, const Dictionary &opts) {
        bool sleep=false;
        if (!ready || links.size() % 12 != 0 || !pressure_options(opts,sleep)) return false;
        auto &sim = cloth.sim;
        const int n = static_cast<int>(sim.current.size());
        std::vector<ez::ExternalLayeredLink> next;
        next.reserve(links.size() / 12);
        for (int k = 0; k < links.size(); k += 12) {
            for (int j = 0; j < 12; ++j) if (!std::isfinite(links[k + j])) return false;
            for (int j=0;j<4;++j) {
                const float id=links[k+j];
                if (id<0 || id>=2147483648.f || std::floor(id)!=id) return false;
                if (sleep && j && size_t(id)>=sim.external_ref_pos.size()) return false;
            }
            ez::ExternalLayeredLink l{};
            l.outer = int(links[k]);
            l.inner[0] = int(links[k + 1]);
            l.inner[1] = int(links[k + 2]);
            l.inner[2] = int(links[k + 3]);
            if (l.outer < 0 || l.outer >= n || l.inner[0] < 0 || l.inner[1] < 0 || l.inner[2] < 0) return false;
            l.bary[0] = links[k + 4]; l.bary[1] = links[k + 5]; l.bary[2] = links[k + 6];
            l.normal_sign = links[k + 7] >= 0.f ? 1.f : -1.f;
            l.min_gap = std::max(0.f, links[k + 8]) * (units*.01f);
            l.max_gap = links[k + 9] * (units*.01f);
            l.stiffness = std::clamp(links[k + 10], 0.f, 1.f);
            l.max_stiffness = std::clamp(links[k + 11], 0.f, 1.f);
            next.push_back(l);
        }
        sim.external_layered.swap(next);
        refresh_pressure(sleep);
        return true;
    }

    // 수동으로 직렬화된 내부 LayeredSpring 링크 설정 (stride=13).
    // [outer, i0, i1, i2, u, v, w, normal_sign, min_gap_cm, max_gap_cm, stiffness, max_gap_stiffness, outer_share]
    bool set_layered_internal_links(const PackedFloat32Array &links) {
        if (!ready || links.size() % 13 != 0) return false;
        auto &sim = cloth.sim;
        const int n = static_cast<int>(sim.current.size());
        std::vector<ez::LayeredLink> next;
        next.reserve(links.size() / 13);
        for (int k = 0; k < links.size(); k += 13) {
            for (int j = 0; j < 13; ++j) if (!std::isfinite(links[k + j])) return false;
            ez::LayeredLink l{};
            l.outer = int(links[k]);
            l.inner[0] = int(links[k + 1]);
            l.inner[1] = int(links[k + 2]);
            l.inner[2] = int(links[k + 3]);
            if (l.outer < 0 || l.outer >= n || l.inner[0] < 0 || l.inner[0] >= n ||
                l.inner[1] < 0 || l.inner[1] >= n || l.inner[2] < 0 || l.inner[2] >= n) return false;
            l.bary[0] = links[k + 4]; l.bary[1] = links[k + 5]; l.bary[2] = links[k + 6];
            l.normal_sign = links[k + 7] >= 0.f ? 1.f : -1.f;
            l.min_gap = std::max(0.f, links[k + 8]) * (units*.01f);
            l.max_gap = links[k + 9] * (units*.01f);
            l.stiffness = std::clamp(links[k + 10], 0.f, 1.f);
            l.max_stiffness = std::clamp(links[k + 11], 0.f, 1.f);
            l.outer_share = std::clamp(links[k + 12], 0.f, 1.f);
            next.push_back(l);
        }
        sim.layered.swap(next);
        sim.layered_stats.internal_count = static_cast<int>(sim.layered.size());
        return true;
    }

    bool update_layered_reference(const PackedVector3Array &inner_positions) {
        if (!ready) return false;
        auto &ref = cloth.sim.external_ref_pos;
        for (int i=0;i<inner_positions.size();++i) if (!valid(inner_positions[i])) return false;
        if (size_t(inner_positions.size())<ref.size()) {
            auto &sim=cloth.sim;
            auto &links=sim.external_layered;
            links.erase(std::remove_if(links.begin(),links.end(),[&](const auto &l) {
                return std::max({l.inner[0],l.inner[1],l.inner[2]})>=inner_positions.size();
            }),links.end());
            refresh_pressure(sim.layer_sleep_mode);
        }
        ref.resize(inner_positions.size());
        for (int i = 0; i < inner_positions.size(); ++i) {
            ref[i] = from_world(inner_positions[i]);
        }
        return true;
    }

    void clear_layered_links() {
        auto &sim = cloth.sim;
        sim.layered.clear();
        sim.external_layered.clear();
        sim.external_ref_pos.clear();
        refresh_pressure(false);
        sim.layered_stats = ez::LayeredStats{};
    }

    Dictionary read_layered_stats() const {
        const auto &st = cloth.sim.layered_stats;
        const float to_cm = 100.f / units;
        const bool has_pre = st.pre_min_gap < 1.e8f;
        const bool has_post = st.post_min_gap < 1.e8f;
        const float pre_cm = has_pre ? st.pre_min_gap * to_cm : 0.f;
        const float post_cm = has_post ? st.post_min_gap * to_cm : 0.f;
        Dictionary out;
        out["count"] = st.internal_count + st.external_count;
        out["internal_count"] = st.internal_count;
        out["external_count"] = st.external_count;
        out["corrections"] = st.corrections;
        out["pre_inversions"] = st.pre_inversions;
        out["post_inversions"] = st.post_inversions;
        out["pre_min_gap_cm"] = pre_cm;
        out["min_gap_cm"] = post_cm;
        out["pre_min_gap_mm"] = pre_cm * 10.f;
        out["min_gap_mm"] = post_cm * 10.f;
        out["solve_ns"] = st.last_solve_ns;
        return out;
    }

    PackedVector3Array advance_from_bones(const Ref<EzClothBoneSolver> &bones,
            const PackedVector4Array &capsules, Transform3D frame, Vector3 acceleration, float dt, bool reset) {
        if (bones.is_null()) return {};
        const auto id = bones->get_reset_id();
        auto points = advance_impl((soft_mask & 1) ? bones->shifted_targets(cloth.weights,rest_offset)
                                                   : bones->surface_targets(), capsules, frame, acceleration, dt,
                              reset || bones != bone_source || id != bone_reset_id,
                              collision_set.is_valid() ? collision_set : bones->get_collision_set(),bones.ptr());
        if (!points.is_empty()) {
            bone_source = bones;
            bone_reset_id = id;
        }
        return points;
    }

    PackedVector3Array advance(const PackedVector3Array &target, const PackedVector4Array &capsules,
                               Transform3D frame, Vector3 acceleration, float dt, bool reset) {
        bone_source.unref();
        return advance_impl(target,capsules,frame,acceleration,dt,reset,collision_set);
    }

private:
    PackedVector3Array advance_impl(const PackedVector3Array &target, const PackedVector4Array &capsules,
                               Transform3D frame, Vector3 acceleration, float dt, bool reset,
                               const Ref<EzClothCollisionSet> &limits, const EzClothBoneSolver *from_bones=nullptr) {
        const auto start_advance=std::chrono::steady_clock::now();
        last_advance_ns=0;
        auto &sim=cloth.sim;
        sim.contacts_this_step.assign(sim.current.size(),0);
        virtual_hits=pinched_count=0;
        std::fill(pinched_mask.begin(),pinched_mask.end(),0);
        if (separation_enabled && !region_pairs.empty()) {
            std::fill(region_shifts.begin(),region_shifts.end(),Vector3());
            for (auto &pair:region_pairs) {
                if (pair.bone_a<0) pair.axis=frame.basis.xform(pair.local_axis);
                else if (!from_bones || !from_bones->input_axis(pair.bone_a,pair.bone_b,pair.axis)) return {};
            }
        }
        sim.reset_layered_stats();
        if (!ready || target.size()!=int(sim.current.size()) || capsules.size()%2 ||
                !valid(acceleration) || !valid(frame.origin) || !frame.basis.is_finite() ||
                !std::isfinite(dt) || dt<0) return {};
        const auto *parent=pin_parent();
        if (parent_id && (!parent || !parent->ready || parent->topology_revision!=parent_revision ||
                          parent->previous_dt<=0)) return {};
        for (int i=0;i<target.size();++i) if (!valid(target[i])) return {};
        shapes.clear();
        for (int i=0;i<capsules.size();i+=2) {
            Vector4 a=capsules[i], b=capsules[i+1];
            if (!a.is_finite() || !b.is_finite() || a.w<0 || b.w<0 || a.w>100 || b.w>100 ||
                    !valid({a.x,a.y,a.z}) || !valid({b.x,b.y,b.z})) return {};
            shapes.push_back({from_world({a.x,a.y,a.z}),from_world({b.x,b.y,b.z}),a.w*units,b.w*units,{}});
        }
        if (!profile.valid_frames(shapes.size()) || (limits.is_valid() && !limits->ready())) return {};
        lod.begin();
        step_us=0;
        if (lod.level>=0) {
            lod.reference.swap(shapes);
            shapes.clear();
        }
        Vec shift=cm(frame.origin-origin);
        reset=reset || sim.movable_count()==0 || previous_dt==0 || dt<=1.e-6f ||
            (teleport>0 && ez::length(shift)>teleport*dt);
        // Detect teleports in driver time. Only the simulation integrates scaled time.
        dt=std::clamp(dt*slow_motion_factor,1.e-6f,steps/frame_rate);
        float retain=profile.active ? 0 : std::pow(1-damping,dt*frame_rate)*(previous_dt>0 ? dt/previous_dt : 1);
        float attraction=profile.active || reference_pose_off ? 0 : sim.scaled_pull(1-std::pow(1-pull,dt*frame_rate));
        Basis delta=frame.basis*basis.transposed();
        sim.curve.max_strain=0;
        const bool shift_targets=(soft_mask & 1) && !from_bones;
        const Vec offset=shift_targets ? from_world(frame.basis.xform(rest_offset)) : Vec{};
        for (int i=0;i<target.size();++i) {
            Vec t=from_world(target[i]);
            if (shift_targets) t+=offset*cloth.weights[i];
            cloth.targets[i]=t;
            Vec &p=sim.current[i], &prev=sim.previous[i];
            if (reset || !sim.inv_mass[i]) { p=prev=t; continue; }
            if (profile.active) {
                // Profile integration stores velocity as a displacement per step.
                if (dt!=previous_dt && previous_dt>0) prev=p-(p-prev)*(dt/previous_dt);
                continue;
            }
            Vec v=(p-prev)*retain;
            Vector3 rel=metres(p)-origin;
            p+=shift*follow+cm(delta.xform(rel)-rel)*rotation;
            if (!reference_pose_off) {
                const float inverse=1-cloth.weights[i];
                p+=(cloth.centres()[i]-p)*(attraction+(1-attraction)*inverse*inverse);
            }
            prev=p-v;
        }
        sim.pose_sleeping(cloth.targets);
        // Set the same fixed state as animated pins before spring/contact passes.
        for (const auto &pin:parent_pins) {
            const int i=pin.child;
            const Vec p=parent->cloth.sim.current[pin.source];
            cloth.targets[i]=sim.current[i]=sim.previous[i]=p*(units/parent->units);
        }
        if (!cloth.distance_targets.empty()) {
            if (profile.active) profile.set_normals(reference_normals);
            if (surface_min_enabled || !sim.distance_springs.empty()) {
                sim.shape=cloth.distance_targets;
                sim.normals.resize(skin.size());
                const Vector3 *src=reference_normals.ptr();
                for (size_t i=0;i<skin.size();++i) sim.normals[i]={src[i].x,src[i].y,src[i].z};
            }
        } else if (surface_min_enabled || !sim.distance_springs.empty()) cloth.compute_target_normals();
        // Linked layers and shared/LOD contacts can move independently of
        // this part's inputs. Always run those paths in full.
        // Wind is specified as dry acceleration. Mass scaling never changes gravity.
        acceleration+=wind*sim.wind_response(wind_scale);
        const bool can_rest=partial_sleep && cloth.distance_targets.empty() && stitches.empty() && !sim.has_interactions() && !reset && lod.level<0 && limits.is_null() &&
            sim.layered.empty() && sim.external_layered.empty() &&
            frame.origin==origin && frame.basis==basis;
        if (!can_rest) rest.wake();
        if (!reset) {
            if (profile.active) profile.prepare_normals(cloth);
            const auto start=std::chrono::steady_clock::now();
            if (last.size()==shapes.size()) for (size_t i=0;i<last.size();++i)
                shapes[i].velocity=(shapes[i].a-last[i].a+shapes[i].b-last[i].b)*(.5f/dt);
            // Optional early pass for moving body shapes, before backend integration.
            if (pre_contacts && lod.level!=4 && limits.is_valid() && !limits->empty()) {
                if (samples!=Samples::Off && virtual_contacts.empty()) project_virtual(*limits.ptr(),dt);
                project_particles(*limits.ptr(),contact_drag(dt));
            }
            if (profile.active) {
                profile.step(cloth,shapes,dt,from_world(acceleration),motion_delta(frame,dt),width);
            } else if (!packed_constraints && sim_mode==2) {
                cloth.step_xpbd(dt,cm(acceleration),0.f,shapes,steps);
            } else if (!can_rest || !rest.begin(cloth,last,shapes,cm(acceleration),dt)) {
                interpolated=shapes;
                for (int k=0;k<steps;++k) {
                    float t=float(k+1)/steps;
                    if (last.size()==shapes.size()) for (size_t i=0;i<last.size();++i) {
                        interpolated[i].a=last[i].a+(shapes[i].a-last[i].a)*t;
                        interpolated[i].b=last[i].b+(shapes[i].b-last[i].b)*t;
                    }
                    if (packed_constraints) substeps.step(sim,dt/steps,cm(acceleration),interpolated,steps,k);
                    else sim.step(dt/steps,cm(acceleration),0,interpolated,passes,width,steps,k);
                    sim.project_volume(cloth.targets);
                }
                if (rail) {
                    if (stretch) cloth.constrain_rail(rail);
                    sim.solve_layered(true);
                } else if (packed_constraints) {
                    if (cloth.distance_targets.empty()) projection.project(cloth,shapes,stretch);
                    else cloth.project(shapes,stretch);
                    sim.solve_layered(true);
                } else if (sim_mode==0) {
                    cloth.project(shapes,stretch);
                } else {
                    sim.project_contacts(shapes,dt,width);
                    sim.solve_layered(true);
                }
                if (can_rest) rest.finish(cloth);
            }
            project_stitches();
            if (surface_min_enabled) for (int i=0;i<int(sim.current.size());++i) {
                if (!sim.inv_mass[i]) continue;
                const Vec n=sim.normals[i];
                const float z=ez::dot(sim.current[i]-cloth.centres()[i],n);
                const float minimum=-.01f*min_slack_cm*units;
                if (z<minimum) sim.current[i]+=n*(minimum-z);
            }
            // Common world-space limits run after every simulation backend.
            // Resolve shared world contacts and commit their velocity corrections.
            const auto contact_start=std::chrono::steady_clock::now();
            const float pad=cloth.radius*.01f*units;
            if (lod.level>=0) lod.project(sim,pad,units);
            if (lod.level!=4 && limits.is_valid() && !limits->empty()) {
                for (int pass=0;pass<contact_iterations;++pass) {
                    bool changed=false;
                    if (samples!=Samples::Off && virtual_contacts.empty()) changed=project_virtual(*limits.ptr(),dt);
                    if (!pass && !virtual_contacts.empty()) {
                        changed=project_particles(*limits.ptr(),contact_drag(dt));
                        if (!project_virtual(*limits.ptr(),dt)) {
                            if (!changed) break;
                            continue;
                        }
                        changed=true;
                    }
                    changed|=project_particles(*limits.ptr(),contact_drag(dt));
                    if (pass && !changed) break;
                }
            }
            const auto end=std::chrono::steady_clock::now();
            lod.contact_us=std::chrono::duration<double,std::micro>(end-contact_start).count();
            step_us=std::chrono::duration<double,std::micro>(end-start).count();
            elapsed+=std::chrono::duration_cast<std::chrono::nanoseconds>(end-start).count();
            lod.audit(sim,pad,units);
        }
        sim.local_forces.clear();
        last=shapes;
        origin=frame.origin;
        basis=frame.basis;
        previous_dt=dt;
        PackedVector3Array result;
        result.resize(target.size());
        auto *out=result.ptrw();
        for (int i=0;i<target.size();++i) {
            out[i]=to_world(sim.current[i]);
            if (!valid(out[i])) { previous_dt=0; return {}; }
        }
        if (separation_enabled) for (const auto &pair:region_pairs) {
            Vector3 shift=sim.volume.separate(out,pair.a,pair.b,pair.axis,pair.gap,
                from_bones ? from_bones->surface_pin_mask() : nullptr);
            region_shifts[pair.a]=shift;
            region_shifts[pair.b]=-shift;
        }
        last_advance_ns=std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now()-start_advance).count();
        return result;
    }
};

static void initialize(ModuleInitializationLevel level) {
    if (level==MODULE_INITIALIZATION_LEVEL_SCENE) {
        ClassDB::register_class<EzClothCollisionSet>();
        ClassDB::register_class<EzClothRibbonConstraints>();
        ClassDB::register_class<EzClothBoneSolver>();
        ClassDB::register_class<EzClothSolver>();
        ClassDB::register_class<EzClothBoneMap>();
        ClassDB::register_class<EzClothSurfaceFrame>();
    }
}
static void terminate(ModuleInitializationLevel) {}

extern "C" GDExtensionBool GDE_EXPORT ezcloth_init(GDExtensionInterfaceGetProcAddress proc,
        GDExtensionClassLibraryPtr library,GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject obj(proc,library,init);
    obj.register_initializer(initialize);
    obj.register_terminator(terminate);
    obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return obj.init();
}
