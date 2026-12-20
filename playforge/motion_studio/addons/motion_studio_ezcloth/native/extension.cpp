#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/variant.hpp>
#include "surface.hpp"

using namespace godot;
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

class EzClothPhaseP : public RefCounted {
    GDCLASS(EzClothPhaseP, RefCounted)
    ez::Surface cloth;
    float damping=0, pull=0, follow=0, rotation=0, teleport=0, frame_rate=60;
    int steps=3, width=8, rail=0;
    bool stretch=true, ready=false;
    float previous_dt=0;
    Vector3 origin;
    Basis basis;
    std::vector<ez::Capsule> last, shapes, interpolated;

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("configure","vertices","triangles","weights","settings"),&EzClothPhaseP::configure);
        ClassDB::bind_method(D_METHOD("advance","targets","capsules","transform","acceleration","dt","reset"),&EzClothPhaseP::advance);
    }

public:
    bool configure(const PackedVector3Array &vertices, const PackedInt32Array &indices,
                   const PackedFloat32Array &alpha, const Dictionary &settings) {
        ready=false;
        if (vertices.size()<3 || vertices.size()>65535 || alpha.size()!=vertices.size() ||
            indices.is_empty() || indices.size()%3 || indices.size()>vertices.size()*12) return false;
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
        cloth.slack=option(settings,"allowedStretch",.04f);
        cloth.radius=option(settings,"particleRadius",1,0,100);
        stretch=settings.get("enableStretch",true);
        bool bend=settings.get("enableBend",true);
        if (!cloth.topology(indices.ptr(),int(indices.size()),option(settings,"standardStiffness",.98f),
                            stretch ? option(settings,"stretchStiffness",.78f) : 0,
                            bend ? option(settings,"bendStiffness",.22f) : 0)) return false;
        sim.prepare(cloth.radius,option(settings,"particleFriction",.2f));
        damping=option(settings,"damping",.054f);
        pull=option(settings,"stiffness",.016f);
        follow=option(settings,"worldDampingLocation",.3f);
        rotation=option(settings,"worldDampingRotation",.2f);
        teleport=bool(settings.get("resetAfterTeleport",true)) ? option(settings,"teleportVelocity",1500,0,1.e6f) : 0;
        frame_rate=option(settings,"targetFramerate",60,1,240);
        steps=int(option(settings,"subSteps",3,1,16));
        rail=int(option(settings,"railWidth",0,0,16));
        if (rail && vertices.size()%rail) return false;
        width=int(option(settings,"particleWidth",8,1,8));
        if (width!=4 && width!=8) width=1;
        previous_dt=0;
        last.clear();
        ready=true;
        return true;
    }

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
            shapes.push_back({cm({a.x,a.y,a.z}),cm({b.x,b.y,b.z}),a.w*100,b.w*100,{}});
        }
        Vec shift=cm(frame.origin-origin);
        reset=reset || previous_dt==0 || dt<=1.e-6f ||
            (teleport>0 && ez::length(shift)>teleport*dt);
        dt=std::clamp(dt,1.e-6f,steps/frame_rate);
        float retain=std::pow(1-damping,dt*frame_rate)*(previous_dt>0 ? dt/previous_dt : 1);
        float attraction=1-std::pow(1-pull,dt*frame_rate);
        Basis delta=frame.basis*basis.transposed();
        for (int i=0;i<target.size();++i) {
            Vec t=cloth.targets[i]=cm(target[i]);
            Vec &p=sim.current[i], &prev=sim.previous[i];
            if (reset || !sim.inv_mass[i]) { p=prev=t; continue; }
            Vec v=(p-prev)*retain;
            Vector3 rel=metres(p)-origin;
            p+=shift*follow+cm(delta.xform(rel)-rel)*rotation;
            float inverse=1-cloth.weights[i];
            p+=(t-p)*(attraction+(1-attraction)*inverse*inverse);
            prev=p-v;
        }
        if (!reset) {
            if (last.size()==shapes.size()) for (size_t i=0;i<last.size();++i)
                shapes[i].velocity=(shapes[i].a-last[i].a+shapes[i].b-last[i].b)*(.5f/dt);
            interpolated=shapes;
            for (int k=0;k<steps;++k) {
                float t=float(k+1)/steps;
                if (last.size()==shapes.size()) for (size_t i=0;i<last.size();++i) {
                    interpolated[i].a=last[i].a+(shapes[i].a-last[i].a)*t;
                    interpolated[i].b=last[i].b+(shapes[i].b-last[i].b)*t;
                }
                sim.step(dt/steps,cm(acceleration),0,interpolated,1,width,steps,k);
            }
            if (rail) {
                if (stretch) cloth.constrain_rail(rail);
            } else cloth.project(shapes,stretch);
        }
        last=shapes;
        origin=frame.origin;
        basis=frame.basis;
        previous_dt=dt;
        PackedVector3Array result;
        result.resize(target.size());
        auto *out=result.ptrw();
        for (int i=0;i<target.size();++i) {
            out[i]=metres(sim.current[i]);
            if (!valid(out[i])) { previous_dt=0; return {}; }
        }
        return result;
    }
};

static void initialize(ModuleInitializationLevel level) {
    if (level==MODULE_INITIALIZATION_LEVEL_SCENE) ClassDB::register_class<EzClothPhaseP>();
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
