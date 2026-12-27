#pragma once
#include "free_sheet.hpp"
#include "contact_candidates.hpp"
#include <cfloat>
#include <initializer_list>

namespace ez {

// Resolve aliases only when configuring the solver. Canonical keys win even
// if their value is false or zero.
inline const char *pose_key(const Dictionary &settings, std::initializer_list<const char *> keys) {
    for (auto key : keys) if (settings.has(key)) return key;
    return *keys.begin();
}

inline const char *pose_mask_key(const Dictionary &settings) {
    return pose_key(settings, {"distanceSpringMask", "referencePoseMask", "reference_pose_mask", "distanceMask", "distance_mask", "localRangeMask", "local_range_mask"});
}

// Single-iteration profile data. Rest data comes from the source rig, not
// from a second topology pass over the retargeted display mesh.
class ConstraintProfile {
    struct Quad : Bend { float curvature; };
    std::vector<Quad> quads;
    std::vector<Vec> normals;
    bool supplied_normals=false;
    std::vector<float> limits;
    std::vector<int> reference_pose_active, radial_active;
    PackedFloat32Array radial_mask;
    float damping=0, units=100;
    std::vector<Transform3D> frames;
    std::vector<Vec> mesh_normals;
    std::vector<int32_t> triangle_ids;
    void update_normals(const std::vector<Vec> &x, std::vector<Vec> &out) const {
        out.assign(x.size(),Vec{});
        const auto &ids=triangle_ids;
        for (size_t i=0;i<ids.size();i+=3) {
            int a=ids[i], b=ids[i+1], c=ids[i+2];
            Vec normal=cross(x[b]-x[a],x[c]-x[a]);
            out[a]+=normal;
            out[b]+=normal;
            out[c]+=normal;
        }
        for (Vec &v:out) {
            float sq=dot(v,v);
            v=sq>1.e-12f ? v*(1.f/std::sqrt(sq)) : Vec{0,1,0};
        }
    }

    ContactCandidates broad_phase;
    void collide(Solver &sim,const Capsule &c,int id,float dt,int width,float band,
                 const std::vector<int> &ids) const {
        if (frames.empty()) {
            sim.collide(c,dt,width);
            return;
        }
        const auto &old=frames[2*id], &now=frames[2*id+1];
        Quaternion q=(now.basis.get_rotation_quaternion()*old.basis.get_rotation_quaternion().inverse()).normalized();
        if (q.w<0) q=-q;
        Vec spin{q.x,q.y,q.z};
        if (band>0 && c.ra==c.rb) {
            // Recover the axis-angle for a small rotation without subtracting
            // almost equal values in acos(w). Tiny twists still move the skin.
            float len=std::sqrt(dot(spin,spin));
            float angle=len*len>FLT_EPSILON ? 2*std::atan2(len,float(q.w)) : 0;
            spin=len>0 ? Vec{q.x*angle/len,q.y*angle/len,q.z*angle/len} : Vec{};
        } else {
            Vector3 omega=q.get_angle()>1.e-5f ? q.get_axis()*q.get_angle() : Vector3();
            spin={omega.x,omega.y,omega.z};
        }
        Vec center{now.origin.x,now.origin.y,now.origin.z};
        Vector3 shift=now.origin-old.origin;
        Vec move{shift.x,shift.y,shift.z};
        if (c.ra!=c.rb) {
            Capsule tapered=c;
            tapered.velocity=move/dt;
            sim.collide(tapered,dt,width,center,spin/dt,band,&ids);
            return;
        }
        Vec axis=c.b-c.a;
        float sq=dot(axis,axis), inv=sq>0 ? 1.f/sq : 0;
        const auto &p=sim.particles[sim.movable.front()];
        const float radius=c.ra+p.Radius;
        const float outer=radius+band;
        for (int i:ids) {
            Vec &x=sim.current[i];
            float t=std::clamp(dot(x-c.a,axis)*inv,0.f,1.f);
            Vec start=c.a+axis*t;
            Vec r=x-start;
            float d=dot(r,r);
            if (d>=outer*outer) continue;
            const float distance=std::sqrt(d);
            Vec n;
            if (d<=1.e-12f) {
                Vec point;
                float gap;
                btCloth::SphereContact(start,c.ra,start,p.Radius,point,n,gap,sq>0 ? &axis : nullptr);
            } else n=r*(1.f/distance);
            Vec point=start+n*c.ra;
            Vec speed=(move+cross(spin,point-center))/dt;
            const float gap=distance-radius;
            if (gap<=0) sim.mark_contact(i);
            Solver::solve_contact(x,sim.previous[i],point,n,speed,dt,p,band,gap,false);
        }
    }
    static Vec cross(Vec a, Vec b) {
        return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x};
    }
    // The original single-step assets use a 12-bit reciprocal square root.
    // Preserve full precision for retargeted centimetre meshes.
    static float inv_sqrt(float sq) {
#if defined(__SSE2__) || defined(_M_X64)
        return _mm_cvtss_f32(_mm_rsqrt_ss(_mm_set_ss(sq)));
#else
        return 1.f/std::sqrt(sq);
#endif
    }
    static float inverse_length(Vec v) {
        return 1.f/std::sqrt(std::max(1.e-16f,dot(v,v)));
    }
    void bend(std::vector<Vec> &x) const {
        for (const auto &q:quads) {
            Vec &a=x[q.ids[0]], &b=x[q.ids[1]], &c=x[q.ids[2]], &d=x[q.ids[3]];
            Vec e=d-c, n=cross(e,a-c), m=cross(b-c,e);
            float u=inverse_length(n), v=inverse_length(m);
            Vec axis=n*u+m*v;
            float denom=u*v*std::max(dot(e,e),1.e-12f);
            Vec correction=axis*(q.curvature*inverse_length(axis)/denom);
            correction+=a*q.weights[0]+b*q.weights[1]+c*q.weights[2]+d*q.weights[3];
            for (int k=0;k<4;++k) x[q.ids[k]]+=correction*q.factors[k];
        }
    }

#if (defined(__SSE2__) || defined(_M_X64)) && (!(defined(__clang__) && defined(_MSC_VER)) || (defined(__AVX2__) && defined(__FMA__)))
    using V=btClothSimd::VectorRegister4Float;
    using XYZ=btClothSimd::FVector3x4;
    using P=Solver::Position4;
    struct Block {
        int ids[4][4];
        V weights[4], factors[4], curvature;
    };
    std::vector<Block> blocks;
    // A quad can only move ahead of quads that share no vertices with it.
    // This keeps the sequential dependencies of both sides of every hinge.
    void pack(int count) {
        std::vector<int> next(count);
        std::vector<std::vector<int>> levels;
        for (int i=0;i<int(quads.size());++i) {
            int level=0;
            for (int id:quads[i].ids) level=std::max(level,next[id]);
            if (level==int(levels.size())) levels.emplace_back();
            levels[level].push_back(i);
            for (int id:quads[i].ids) next[id]=level+1;
        }
        for (const auto &level:levels) for (size_t j=0;j<level.size();j+=4) {
            Block b;
            int lane[4];
            for (int i=0;i<4;++i) lane[i]=level[std::min(j+i,level.size()-1)];
            for (int k=0;k<4;++k) {
                for (int i=0;i<4;++i) b.ids[k][i]=quads[lane[i]].ids[k];
                b.weights[k]=btClothSimd::VectorGather4(lane,[&](int i){return quads[i].weights[k];});
                b.factors[k]=btClothSimd::VectorGather4(lane,[&](int i){return quads[i].factors[k];});
            }
            b.curvature=btClothSimd::VectorGather4(lane,[&](int i){return quads[i].curvature;});
            blocks.push_back(b);
        }
    }
    static XYZ load4(const P *p,const int *ids) {
        __m128 x=_mm_load_ps(&p[ids[0]].x), y=_mm_load_ps(&p[ids[1]].x);
        __m128 z=_mm_load_ps(&p[ids[2]].x), w=_mm_load_ps(&p[ids[3]].x);
        _MM_TRANSPOSE4_PS(x,y,z,w);
        return {{V{x},V{y},V{z}}};
    }
    static void store4(P *p,const int *ids,XYZ a) {
        __m128 x=a[0].Value,y=a[1].Value,z=a[2].Value,w=_mm_setzero_ps();
        _MM_TRANSPOSE4_PS(x,y,z,w);
        _mm_store_ps(&p[ids[0]].x,x);
        _mm_store_ps(&p[ids[1]].x,y);
        _mm_store_ps(&p[ids[2]].x,z);
        _mm_store_ps(&p[ids[3]].x,w);
    }
    static XYZ cross4(XYZ a,XYZ b) {
        return {{a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]}};
    }
    V inv4(XYZ a) const {
        using namespace btClothSimd;
        V sq=VectorMax(btCloth::Dot(a,a),VectorSetFloat1(1.e-16f));
        V inv{_mm_rsqrt_ps(sq.Value)};
        return units==1 ? inv : inv*(VectorSetFloat1(1.5f)-sq*VectorSetFloat1(.5f)*inv*inv);
    }
    bool packed_solve(Solver &sim,int width) const {
        using namespace btClothSimd;
        if (sim.pairs.empty() && blocks.empty()) return true;
        if (width<4 || (sim.aligned.empty() && !sim.pairs.empty())) return false;
        if (sim.aligned.empty()) return false;
        P *p=sim.aligned.data();
        for (size_t i=0;i<sim.current.size();++i) {
            Vec v=sim.current[i];
            p[i]={v.x,v.y,v.z,0};
        }
        if (!sim.pairs.empty()) {
            for (int i=0; i<sim.standard_iterations; ++i)
                btCloth::SpringFast::SolveStandardFast(sim.plan,p,1,1,1,sim.standard_rest_scale(),1,width,
                    btCloth::SpringFast::ESchedulerMode::ExactDag,units==1);
        }
        for (int pass=0;pass<sim.bend_iterations;++pass) for (const Block &q:blocks) {
            XYZ a=load4(p,q.ids[0]), b=load4(p,q.ids[1]), c=load4(p,q.ids[2]), d=load4(p,q.ids[3]);
            XYZ e=d-c, n=cross4(e,a-c), m=cross4(b-c,e);
            V u=inv4(n), v=inv4(m);
            XYZ axis=n*u+m*v;
            V denom=u*v*VectorMax(btCloth::Dot(e,e),VectorSetFloat1(1.e-12f));
            XYZ correction=axis*(q.curvature*inv4(axis)/denom);
            correction+=a*q.weights[0]+b*q.weights[1]+c*q.weights[2]+d*q.weights[3];
            store4(p,q.ids[0],a+correction*q.factors[0]);
            store4(p,q.ids[1],b+correction*q.factors[1]);
            store4(p,q.ids[2],c+correction*q.factors[2]);
            store4(p,q.ids[3],d+correction*q.factors[3]);
        }
        for (int i:sim.movable) sim.current[i]={p[i].x,p[i].y,p[i].z};
        return true;
    }
#else
    void pack(int) {}
    bool packed_solve(Solver &,int) const { return false; }
#endif

public:
    bool active=false;
    int active_quad_count() const { return static_cast<int>(quads.size()); }
    bool min_only=false, min_enabled=true;
    float bend_gain=1.f;
    void set_min_slack(float cm) { std::fill(limits.begin(),limits.end(),-.01f*units*cm); }
    bool limit_reference_pose_travel=false;
    float radial_strength(int i) const { return radial_mask.is_empty() ? 1.f : radial_mask[i]; }
    bool radial_enabled(int i) const { return radial_strength(i)>0.f; }
    const auto &radial_indices() const { return min_only ? radial_active : reference_pose_active; }
    int active_reference_pose_count() const { return min_only && !limit_reference_pose_travel ? 0 : static_cast<int>(radial_indices().size()); }
    int active_min_normal_count() const { return min_enabled ? static_cast<int>(reference_pose_active.size()) : 0; }
    bool configure(Surface &s, const Dictionary &data, const PackedInt32Array &indices, float scale,
                   bool reference_pose_off=false, bool bend_enabled=true) {
        units=scale;
        for (float &r:s.travel) r*=units*.01f;
        triangle_ids.assign(indices.ptr(),indices.ptr()+indices.size());
        Solver &sim=s.sim;
        const int count=int(sim.current.size());
        auto read=[&](const char *name,int stride) {
            PackedFloat32Array a=data.get(name,PackedFloat32Array());
            if (a.is_empty()) return a;
            if (a.size()%stride || a.size()>int64_t(count)*stride*12) return PackedFloat32Array{};
            for (int i=0;i<a.size();++i)
                if (!std::isfinite(a[i]) || std::abs(a[i])>1.e7f) return PackedFloat32Array{};
            return a;
        };
        auto ids=[&](float v){return v>=0 && v<count && v==int(v);};
        // A graph of springs alone does not require animated normals or motion curves.
        // A signed lower plane can optionally share the radial travel constraint.
        min_only=data.has("minNormalCm");
        if (min_only && data.has("normalCm")) return false;
        if (min_only || data.has("normalCm")) {
            auto ranges=read(min_only ? "minNormalCm" : "normalCm",1);
            if (ranges.size()!=count) return false;
            limits.assign(ranges.ptr(),ranges.ptr()+count);
            for (float &r:limits) { if (!min_only && r<0) return false; r*=units*.01f; }
        }
        const auto mask_key=pose_mask_key(data);
        if (data.has(mask_key)) {
            PackedFloat32Array dmask=data.get(mask_key,PackedFloat32Array());
            if (!dmask.is_empty()) {
                if (dmask.size()!=count) return false;
                s.reference_pose_mask.assign(count, 1.f);
                for (int i=0;i<count;++i) {
                    if (!std::isfinite(dmask[i]) || dmask[i]<0.f) return false;
                    s.reference_pose_mask[i]=dmask[i];
                }
            }
        }
        // Radial travel may be disabled independently of minimum-normal clearance.
        radial_mask=read("radialMask",1);
        if (data.has("radialMask") && radial_mask.size()!=count) return false;
        for (int i=0;i<radial_mask.size();++i) if (radial_mask[i]<0.f || radial_mask[i]>1.f) return false;
        // Keep the independently selected Min Normal planes.
        if (reference_pose_off) {
            radial_mask.resize(count);
            radial_mask.fill(0.f);
        }
        radial_active.clear();
        reference_pose_active.clear();
        for (int i=0;i<count;++i) {
            if (sim.inv_mass[i]<=0.f) continue;
            const float dw = (i<int(s.reference_pose_mask.size())) ? s.reference_pose_mask[i] : 1.f;
            if (limits.empty() || dw<=0.f) continue;
            if (min_only && radial_enabled(i)) radial_active.push_back(i);
            if (min_only || radial_enabled(i)) reference_pose_active.push_back(i);
        }
        damping=float(data.get("dampingPerSecond",0.f));
        if (!(damping>=0 && damping<=1)) return false;
        for (int type=0;type<2;++type) {
            const char *key = type ? "tethers" : "links";
            if (data.has(key)) {
                PackedFloat32Array raw_check = data.get(key, PackedFloat32Array());
                if (!raw_check.is_empty()) {
                    auto rows=read(key,4);
                    if (rows.is_empty()) return false;
                    for (int i=0;i<rows.size();i+=4) {
                        if (!ids(rows[i]) || !ids(rows[i+1]) || rows[i+2]<0 || rows[i+3]<0) return false;
                        int a=int(rows[i]), b=int(rows[i+1]);
                        float sum=sim.inv_mass[a]+sim.inv_mass[b];
                        if (a==b || !sum || (type && (sim.inv_mass[a] || !sim.inv_mass[b]))) return false;
                        if (rows[i+3]<=0.f) continue; // Exclude zero-stiffness springs.
                        // Solver::prepare normalizes by the combined inverse mass.
                        float k=rows[i+3]*(type ? 1.f : sum);
                        (type ? sim.stretch : sim.standard).push_back({a,b,rows[i+2]*(units*.01f),k});
                    }
                }
            }
        }
        quads.clear();
        if (bend_enabled && data.has("quads")) {
            PackedFloat32Array raw_q = data.get("quads", PackedFloat32Array());
            if (!raw_q.is_empty()) {
                auto rows=read("quads",10);
                if (rows.is_empty()) return false;
                for (int i=0;i<rows.size();i+=10) {
                    Quad q{};
                    for (int j=0;j<4;++j) {
                        if (!ids(rows[i+j])) return false;
                        int p=q.ids[j]=int(rows[i+j]);
                        q.weights[j]=rows[i+4+j];
                        q.factors[j]=q.weights[j]*rows[i+8]*sim.inv_mass[p]*bend_gain;
                    }
                    q.curvature=rows[i+9]*(100.f/units);
                    for (int j=0;j<4;++j) for (int k=0;k<j;++k)
                        if (q.ids[j]==q.ids[k]) return false;
                    if (std::abs(rows[i+8])<=1.e-12f) continue; // Exclude zero-stiffness bend quads.
                    quads.push_back(q);
                }
            }
        }
        if (!quads.empty()) pack(count);
        active=true;
        return true;
    }

    bool set_frames(const Array &transforms) {
        if (!active || transforms.size()%2 || transforms.size()>128) return false;
        std::vector<Transform3D> next;
        for (int i=0;i<transforms.size();++i) {
            if (transforms[i].get_type()!=Variant::TRANSFORM3D) return false;
            Transform3D frame=transforms[i];
            if (!frame.is_finite() || std::abs(frame.basis.determinant()-1)>0.01f) return false;
            frame.origin*=units;
            next.push_back(frame);
        }
        frames.swap(next);
        return true;
    }
    bool valid_frames(size_t n) const { return frames.empty() || frames.size()==2*n; }
    const auto &bend_quads() const { return quads; }
    const auto &limit_indices() const { return reference_pose_active; }
    float minimum(int i) const { return min_only ? limits[i] : 0.f; }
    const std::vector<Vec> &reference_normals(const Surface &s, std::vector<Vec> &fallback) const {
        if (!normals.empty()) return normals;
        update_normals(s.targets,fallback);
        return fallback;
    }
    void prepare_normals(const Surface &s) {
        if ((!min_only || min_enabled) && !reference_pose_active.empty() && !supplied_normals) update_normals(s.targets,normals);
    }
    bool set_normals(const PackedVector3Array &input) {
        if (!active || input.size()!=int(limits.size())) return false;
        for (int i=0;i<input.size();++i) if (!input[i].is_finite() || input[i].length_squared()>4) return false;
        supplied_normals=true;
        normals.resize(input.size());
        for (int i=0;i<input.size();++i) normals[i]={input[i].x,input[i].y,input[i].z};
        return true;
    }

    void step(Surface &s, const std::vector<Capsule> &shapes, float dt, Vec gravity,
              const Transform3D &motion, int width) {
        auto &sim=s.sim;
        auto &x=sim.current;
        const float retain=std::pow(1-damping,dt);
        const Vec g=gravity*(dt*dt);
        const auto &normal=normals;
        bool transfer=motion!=Transform3D();
        // On original-scale rigs a particle can hand off between a round
        // joint and a tapered limb. Stabilize both sides of that transition.
        const bool tapered=units==1 && !frames.empty() && !sim.movable.empty() &&
            std::any_of(shapes.begin(),shapes.end(),[](const Capsule &c){return c.ra!=c.rb;});
        // One radius is shared by all particles in this profile.
        const float band=tapered ? sim.particles[sim.movable.front()].Radius/64.f : 0.f;
        for (int i:sim.movable) {
            Vec p=x[i], v=(p-sim.previous[i])*retain;
            if (transfer) {
                Vector3 t=motion.xform(Vector3(p.x,p.y,p.z));
                Vector3 w=motion.basis.xform(Vector3(v.x,v.y,v.z));
                p={t.x,t.y,t.z};
                v={w.x,w.y,w.z};
            }
            sim.previous[i]=p;
            x[i]=p+v+g;
        }
        if (sim.has_interactions()) sim.apply_inputs(dt);
        // Apply reference pose/normal leash ONLY on root-masked/active vertices (long-chain tips skip this entirely).
        if (!min_only) for (int pass=0;pass<sim.distance_iterations;++pass) for (int i:reference_pose_active) {
            Vec pred=x[i];
            Vec delta=pred-s.centres()[i];
            float r=s.travel[i];
            if (tapered) {
                // Project both limits using the same normalized direction.
                // Work on the prediction directly to avoid a second round trip
                // through the moving anchor near the contact boundary.
                Vec rel=delta+Vec{FLT_EPSILON,FLT_EPSILON,FLT_EPSILON};
                float sq=dot(rel,rel);
                float inv=sq>1.e-16f ? inv_sqrt(sq) : 0;
                float dist=sq*inv;
                Vec dir=rel*inv;
                float z=std::min(r,dist)*dot(dir,normal[i]);
                x[i]=pred+dir*std::min(0.f,r-dist)+normal[i]*(std::clamp(z,0.f,limits[i])-z);
                continue;
            }
            float sq=dot(delta,delta);
            if (units!=1) {
                if (sq>r*r) delta=delta*(r/std::sqrt(sq));
            } else if (sq>1.e-16f) {
                float inv=inv_sqrt(sq);
                delta+=delta*inv*std::min(0.f,r-sq*inv);
            }
            float z=dot(delta,normal[i]);
            delta+=normal[i]*(std::clamp(z,0.f,limits[i])-z);
            x[i]=s.centres()[i]+delta;
        }
        if (sim.curve.enabled || !packed_solve(sim,width)) {
            sim.solve_standard(width,1);
            for (int pass=0;pass<sim.bend_iterations;++pass) bend(x);
        }
        for (int pass=0;pass<sim.stretch_iterations;++pass) {
            for (const Link &l:sim.stretch) {
                Vec d=x[l.b]-x[l.a];
                float sq=dot(d,d);
                if (units!=1) {
                    if (sq>l.rest*l.rest) x[l.b]+=d*((l.rest/std::sqrt(sq)-1)*l.stiffness);
                } else if (sq>1.e-16f) {
                    float inv=inv_sqrt(sq);
                    x[l.b]+=d*inv*(std::min(0.f,l.rest-sq*inv)*l.stiffness);
                }
            }
        }
        sim.project_volume(s.targets);
        // Enforce the one-sided plane after stretch, before contact projection.
        if (min_only && limit_reference_pose_travel) for (int pass=0;pass<sim.distance_iterations;++pass) for (int i:radial_active) {
            const Vec delta=x[i]-s.centres()[i];
            const float r=s.travel[i], sq=dot(delta,delta);
            if (sq>r*r) {
                const Vec bound=s.centres()[i]+delta*(r/std::sqrt(sq));
                const float k=radial_strength(i);
                x[i]=k==1.f ? bound : x[i]+(bound-x[i])*k;
            }
        }
        // Minimum-normal clearance is its own enable-controlled constraint and
        // stays independent of the radial distance pass count.
        if (min_only && min_enabled) for (int i:reference_pose_active) {
            float z=dot(x[i]-s.centres()[i],normal[i]);
            if (z<limits[i]) x[i]+=normal[i]*(limits[i]-z);
        }
        // Small rigs are cheaper to scan directly than to pack and refresh.
        // 충돌 활성 마스크가 반영된 collidable 목록만 캡슐 충돌 검사에 전달한다.
        if (!frames.empty() && shapes.size()>=12 && sim.collidable.size()>=32) {
            broad_phase.visit(sim.collidable,x,sim.particles[sim.collidable.front()].Radius,shapes,band,
                [&](int j,const std::vector<int> &ids) { collide(sim,shapes[j],j,dt,width,band,ids); });
        } else if (!sim.collidable.empty()) {
            for (int j=0;j<int(shapes.size());++j) collide(sim,shapes[j],j,dt,width,band,sim.collidable);
        }
        // 충돌 보정 직후 LayeredSpring 법선 분리 제약을 적용한다(링크 없으면 0 ns).
        sim.solve_layered(true);
        update_normals(x,mesh_normals);
        frames.clear();
        supplied_normals=false; // Retain the last directions for debug reads.
    }
};
} // namespace ez
