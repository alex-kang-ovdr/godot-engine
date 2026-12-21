#pragma once
#include "free_sheet.hpp"
#include "ten_projection.hpp"
#include "ten_profile.hpp"
#include "ten_substeps.hpp"
#include <chrono>

// TEN keeps the animated anchors, body colliders and per-vertex travel limits.
// GDScript performs skinning outside the measured simulation interval.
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
bool valid(Vector3 v) { return v.is_finite() && v.length_squared()<1.e12f; }
}

class EzClothTen : public RefCounted {
    GDCLASS(EzClothTen, RefCounted)
    ez::Surface cloth;
    ez::TenProjection projection;
    ez::TenProfile profile;
    // Clip inputs and source constraints use SI. Legacy links use centimetres.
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
    std::vector<Transform3D> palette;
    int64_t render_count=0, transfer_ns=0, skin_ns=0;
    int64_t elapsed = 0;
    ez::TenSubsteps substeps;
    float damping=0, pull=0, follow=0, rotation=0, teleport=0, frame_rate=60, friction=.2f;
    float standard_k=.98f, stretch_k=.78f, bend_k=.22f;
    int steps=3, width=8, rail=0;
    bool enable_standard=true, stretch=true, enable_bend=true, ready=false;
    float previous_dt=0;
    Vector3 origin;
    Basis basis;
    std::vector<ez::Capsule> last, shapes, interpolated;

    void apply_tuning_options(const Dictionary &settings) {
        cloth.slack=option(settings,"allowedStretch",.04f,0,2.f);
        cloth.radius=option(settings,"particleRadius",1,0,100);
        friction=option(settings,"particleFriction",.2f);
        enable_standard=settings.get("enableStandard",true);
        stretch=settings.get("enableStretch",true);
        enable_bend=settings.get("enableBend",true);
        standard_k=option(settings,"standardStiffness",.98f);
        stretch_k=option(settings,"stretchStiffness",.78f);
        bend_k=option(settings,"bendStiffness",.22f);
        damping=option(settings,"damping",.054f);
        pull=option(settings,"stiffness",.016f);
        follow=option(settings,"worldDampingLocation",.3f);
        rotation=option(settings,"worldDampingRotation",.2f);
        teleport=bool(settings.get("resetAfterTeleport",true)) ? option(settings,"teleportVelocity",1500,0,1.e6f) : 0;
        frame_rate=option(settings,"targetFramerate",60,1,240);
        steps=int(option(settings,"subSteps",3,1,16));

        width=int(option(settings,"particleWidth",8,1,8));
        if (width!=4 && width!=8) width=1;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("configure","vertices","triangles","weights","settings"),&EzClothTen::configure);
        ClassDB::bind_method(D_METHOD("skin_proxy","vertices","joints","weights","transforms"),&EzClothTen::skin_proxy);
        ClassDB::bind_method(D_METHOD("read_skin_ns"),&EzClothTen::read_skin_ns);
        ClassDB::bind_method(D_METHOD("bind_render","ids","weights","travel_cm"),&EzClothTen::bind_render);
        ClassDB::bind_method(D_METHOD("bind_triangles","rows","count"),&EzClothTen::bind_triangles);
        ClassDB::bind_method(D_METHOD("transfer_motion","skin","animated"),&EzClothTen::transfer_clip);
        ClassDB::bind_method(D_METHOD("transfer","skin"),&EzClothTen::transfer);
        ClassDB::bind_method(D_METHOD("read_transfer_ns"),&EzClothTen::read_transfer_ns);
        ClassDB::bind_method(D_METHOD("set_collider_frames","frames"),&EzClothTen::set_collider_frames);
        ClassDB::bind_method(D_METHOD("set_reference_normals","normals"),&EzClothTen::set_reference_normals);
        ClassDB::bind_method(D_METHOD("read_ns"),&EzClothTen::read_ns);
        ClassDB::bind_method(D_METHOD("advance","targets","capsules","transform","acceleration","dt","reset"),&EzClothTen::advance);
    }

public:
    bool set_collider_frames(const Array &values) { return profile.set_frames(values); }
    bool set_reference_normals(const PackedVector3Array &values) { return profile.set_normals(values); }
    bool configure(const PackedVector3Array &vertices, const PackedInt32Array &indices,
                   const PackedFloat32Array &alpha, const Dictionary &settings) {
        ready=false;
        elapsed=0;
        attachments.clear();
        faces.clear();
        display_count=0;
        render_count=transfer_ns=skin_ns=0;
        if (vertices.size()<3 || vertices.size()>65535 || alpha.size()!=vertices.size() ||
            indices.is_empty() || indices.size()%3 || indices.size()>vertices.size()*12) return false;
        units=bool(settings.get("sourceMotion",false)) && settings.has("tenProfile") ? 1.f : 100.f;
        cloth=ez::Surface{};
        auto &sim=cloth.sim;
        float mass=option(settings,"particleMass",15,.001f,10000);
        float travel=option(settings,"maxTravelCm",45,0,10000);
        PackedFloat32Array ranges=settings.get("travelCm",PackedFloat32Array());
        if (!ranges.is_empty() && ranges.size()!=vertices.size()) return false;
        float fixed=option(settings,"fixedVertexAlpha",10,0,255)/255;
        for (int i=0;i<vertices.size();++i) {
            float w=alpha[i];
            if (!valid(vertices[i]) || !std::isfinite(w) || w<0 || w>1) return false;
            float range=ranges.is_empty() ? w*travel : ranges[i];
            if (!std::isfinite(range) || range<0 || range>10000) return false;
            if (w<=fixed || range==0) w=0;
            cloth.weights.push_back(w);
            cloth.travel.push_back(w>0 ? range : 0);
            sim.current.push_back(cm(vertices[i]));
            sim.inv_mass.push_back(w>0 ? 1/mass : 0.f);
        }
        apply_tuning_options(settings);
        if (!cloth.topology(indices.ptr(),int(indices.size()),
                            enable_standard ? standard_k : 0.f,
                            stretch ? stretch_k : 0.f,
                            enable_bend ? bend_k : 0.f)) return false;
        profile=ez::TenProfile{};
        transfer_motion.clear();
        if (settings.has("tenProfile")) {
            Dictionary data=settings["tenProfile"];
            sim.standard.clear();
            sim.stretch.clear();
            sim.bend.clear();
            if (steps!=1 || !profile.configure(cloth,data,indices,units)) return false;
            if (bool(data.get("transferMotion",false))) transfer_motion=data["motion"];
            sim.prepare(cloth.radius*(units*.01f),friction);
            previous_dt=0;
            last.clear();
            ready=true;
            return true;
        }
        if (!ez::pack_fold_links(sim, bend_k)) return false;
        std::vector<ez::Link> tethers;
        tethers.swap(sim.stretch);
        sim.prepare(cloth.radius,friction);
        rail=int(option(settings,"railWidth",0,0,16));
        if (rail && vertices.size()%rail) return false;
        if (!rail) projection.prepare(cloth);
        substeps.prepare(sim,std::move(tethers),width);
        previous_dt=0;
        last.clear();
        ready=true;
        return true;
    }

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
    int64_t read_ns() { auto result=elapsed; elapsed=0; return result; }

    PackedVector3Array advance(const PackedVector3Array &target, const PackedVector4Array &capsules,
                               Transform3D frame, Vector3 acceleration, float dt, bool reset) {
        auto &sim=cloth.sim;
        if (!ready || target.size()!=int(sim.current.size()) || capsules.size()%2 ||
                !valid(acceleration) || !valid(frame.origin) || !frame.basis.is_finite() ||
                !std::isfinite(dt) || dt<0) return {};
        for (int i=0;i<target.size();++i) if (!valid(target[i])) return {};
        shapes.clear();
        for (int i=0;i<capsules.size();i+=2) {
            Vector4 a=capsules[i], b=capsules[i+1];
            if (!a.is_finite() || !b.is_finite() || a.w<0 || b.w<0 || a.w>100 || b.w>100 ||
                    !valid({a.x,a.y,a.z}) || !valid({b.x,b.y,b.z})) return {};
            shapes.push_back({from_world({a.x,a.y,a.z}),from_world({b.x,b.y,b.z}),a.w*units,b.w*units,{}});
        }
        if (!profile.valid_frames(shapes.size())) return {};
        Vec shift=cm(frame.origin-origin);
        reset=reset || previous_dt==0 || dt<=1.e-6f ||
            (teleport>0 && ez::length(shift)>teleport*dt);
        dt=std::clamp(dt,1.e-6f,steps/frame_rate);
        float retain=profile.active ? 0 : std::pow(1-damping,dt*frame_rate)*(previous_dt>0 ? dt/previous_dt : 1);
        float attraction=profile.active ? 0 : 1-std::pow(1-pull,dt*frame_rate);
        Basis delta=frame.basis*basis.transposed();
        for (int i=0;i<target.size();++i) {
            Vec t=cloth.targets[i]=from_world(target[i]);
            Vec &p=sim.current[i], &prev=sim.previous[i];
            if (reset || !sim.inv_mass[i]) { p=prev=t; continue; }
            if (profile.active) continue;
            Vec v=(p-prev)*retain;
            Vector3 rel=metres(p)-origin;
            p+=shift*follow+cm(delta.xform(rel)-rel)*rotation;
            float inverse=1-cloth.weights[i];
            p+=(t-p)*(attraction+(1-attraction)*inverse*inverse);
            prev=p-v;
        }
        if (!reset) {
            if (profile.active) profile.prepare_normals(cloth);
            const auto start=std::chrono::steady_clock::now();
            if (last.size()==shapes.size()) for (size_t i=0;i<last.size();++i)
                shapes[i].velocity=(shapes[i].a-last[i].a+shapes[i].b-last[i].b)*(.5f/dt);
            if (profile.active) {
                profile.step(cloth,shapes,dt,from_world(acceleration),motion_delta(frame,dt),width);
            } else {
                interpolated=shapes;
                for (int k=0;k<steps;++k) {
                    float t=float(k+1)/steps;
                    if (last.size()==shapes.size()) for (size_t i=0;i<last.size();++i) {
                        interpolated[i].a=last[i].a+(shapes[i].a-last[i].a)*t;
                        interpolated[i].b=last[i].b+(shapes[i].b-last[i].b)*t;
                    }
                    substeps.step(sim,dt/steps,cm(acceleration),interpolated,steps,k);
                }
                if (rail) {
                    if (stretch) cloth.constrain_rail(rail);
                } else {
                    projection.project(cloth,shapes,stretch);
                }
            }
            elapsed+=std::chrono::duration_cast<std::chrono::nanoseconds>(
                std::chrono::steady_clock::now()-start).count();
        }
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
        return result;
    }
};
