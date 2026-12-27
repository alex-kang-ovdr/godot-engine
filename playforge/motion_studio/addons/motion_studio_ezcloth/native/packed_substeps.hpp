#pragma once

#include "free_sheet.hpp"

#if (defined(__SSE2__) || defined(_M_X64)) && (!(defined(__clang__) && defined(_MSC_VER)) || (defined(__AVX2__) && defined(__FMA__)))
#define EZCLOTH_PACKED_SSE 1
#else
#define EZCLOTH_PACKED_SSE 0
#endif

namespace ez {

// The caller supplies gravity only and pins remain fixed within a frame. Fuse
// contacts and Verlet into the packed spring input for meshes where each
// moving vertex has one independent tether. Keep the exact spring order.
class PackedSubsteps {
    int width = 1;
    std::vector<Link> links;
#if EZCLOTH_PACKED_SSE
    using V = btClothSimd::VectorRegister4Float;
    using XYZ = btClothSimd::FVector3x4;
    struct Group {
        int ids[4], anchors[4];
        V rest, rest_sq, stiffness;
    };
    struct Contact {
        XYZ start, axis, velocity;
        V radius, inv_sq, axial_limit;
        bool has_axis;

        explicit Contact(const Capsule &s) {
            using namespace btClothSimd;
            start=XYZ::Broadcast(s.a);
            velocity=XYZ::Broadcast(s.velocity);
            Vec d=s.b-s.a;
            axis=XYZ::Broadcast(d);
            float sq=dot(d,d);
            has_axis=sq>1.e-8f;
            inv_sq=VectorSetFloat1(sq>0 ? 1.f/sq : 0.f);
            axial_limit=VectorSetFloat1(.99999f*sq);
            radius=VectorSetFloat1(s.ra);
        }

        bool apply(XYZ &p, XYZ &old, V dt, V reach, V friction) const {
            using namespace btClothSimd;
            const V zero=VectorSetFloat1(0), one=VectorSetFloat1(1);
            V t=VectorMin(one,VectorMax(zero,btCloth::Dot(p-start,axis)*inv_sq));
            XYZ center=start+axis*t;
            XYZ d=p-center;
            V len=VectorSqrt(btCloth::Dot(d,d));
            V hit=VectorCompareGT(zero,len-radius-reach);
            if (!VectorMaskBits(hit)) return true;
            if (VectorAnyGreaterThan(VectorSetFloat1(1.e-8f),len)) return false;
            XYZ normal=d*(one/len);
            V axial=btCloth::Dot(normal,axis);
            if (has_axis && VectorAnyGreaterThan(axial*axial,axial_limit)) return false;
            XYZ point=center+normal*radius;
            normal=normal*(one/VectorSqrt(btCloth::Dot(normal,normal)));
            XYZ x=p, y=old;
            btCloth::SolveContact(x,y,point,normal,velocity,dt,reach,friction);
            for (int k=0;k<3;++k) {
                p[k]=VectorSelect(hit,x[k],p[k]);
                old[k]=VectorSelect(hit,y[k],old[k]);
            }
            return true;
        }
    };
    std::vector<Contact> contacts;
    std::vector<Group> groups;
    std::vector<int> pins;
    std::vector<Vec> history;

    bool integrate(Solver &sim, float dt, Vec gravity, const std::vector<Capsule> &shapes) {
        using namespace btClothSimd;
        // Use direct packet tests for short lists of uniform capsules.
        // Tapered shapes keep the general solver's centerline handling.
        // 충돌 비활성 파티클이 섞인 경우 일반 Solver::step()의 collidable 필터링 경로로 폴백한다.
        if (groups.empty() || shapes.size()>5 || sim.collidable.size()!=sim.movable.size()) return false;
        contacts.clear();
        for (const auto &s : shapes) {
            if (s.ra!=s.rb) return false;
            contacts.emplace_back(s);
        }
        const auto &particle=sim.particles[sim.movable.front()];
        const V radius=VectorSetFloat1(particle.Radius), friction=VectorSetFloat1(particle.Friction);
        const V step=VectorSetFloat1(dt), step_sq=VectorSetFloat1(dt*dt);
        const V mass=VectorSetFloat1(particle.Mass), inv=VectorSetFloat1(particle.InverseMass);
        const V one=VectorSetFloat1(1), zero=VectorSetFloat1(0);
        const XYZ accel=XYZ::Broadcast(gravity);
        // Stage both outputs until all groups succeed. A centerline fallback
        // must start with the unmodified positions and history.
        for (const auto &g : groups) {
            XYZ p=XYZ::Gather(g.ids,sim.current.data()), old=XYZ::Gather(g.ids,sim.previous.data());
            for (const auto &contact:contacts)
                if (!contact.apply(p,old,step,radius,friction)) return false;
            p.Scatter(g.ids,history.data(),15);
            for (int k=0;k<3;++k)
                p[k]=Verlet(p[k],old[k],zero,accel[k],mass,inv,one,step_sq);
            __m128 a=p[0].Value,b=p[1].Value,c=p[2].Value,d=zero.Value;
            _MM_TRANSPOSE4_PS(a,b,c,d);
            _mm_store_ps(&sim.aligned[g.ids[0]].x,a);
            _mm_store_ps(&sim.aligned[g.ids[1]].x,b);
            _mm_store_ps(&sim.aligned[g.ids[2]].x,c);
            _mm_store_ps(&sim.aligned[g.ids[3]].x,d);
        }
        for (int i : pins) {
            Vec x=sim.current[i];
            sim.aligned[i]={x.x,x.y,x.z,0};
            history[i]=sim.previous[i];
        }
        sim.previous.swap(history);
        return true;
    }

    void solve(Solver &sim) const {
        using namespace btClothSimd;
        for (int i=0; i<sim.standard_iterations; ++i)
            btCloth::SpringFast::SolveStandardFast(sim.plan,sim.aligned.data(),1,
                sim.stretch_limit,sim.compression_limit,sim.standard_rest_scale(),1,width);
        const V one=VectorSetFloat1(1.f);
        for (int pass=0;pass<sim.stretch_iterations;++pass) {
            for (const auto &g : groups) {
                __m128 a=_mm_load_ps(&sim.aligned[g.ids[0]].x), b=_mm_load_ps(&sim.aligned[g.ids[1]].x);
                __m128 c=_mm_load_ps(&sim.aligned[g.ids[2]].x), d=_mm_load_ps(&sim.aligned[g.ids[3]].x);
                _MM_TRANSPOSE4_PS(a,b,c,d);
                XYZ x{{V{a},V{b},V{c}}};
                XYZ delta=x-XYZ::Gather(g.anchors,sim.current.data());
                V sq=btCloth::Dot(delta,delta);
                V active=VectorCompareGT(sq,g.rest_sq);
                if (VectorMaskBits(active)) {
                    V len=VectorSqrt(VectorSelect(active,sq,one));
                    XYZ corrected=x+delta*((g.rest/len-one)*g.stiffness);
                    for (int k=0;k<3;++k) x[k]=VectorSelect(active,corrected[k],x[k]);
                }
                x.Scatter(g.ids,sim.current.data(),15);
            }
            if (pass+1<sim.stretch_iterations) for (size_t i=0;i<sim.current.size();++i) {
                const Vec v=sim.current[i];
                sim.aligned[i]={v.x,v.y,v.z,0};
            }
        }
    }
#endif

public:
    const std::vector<Link> &stretch_links() const { return links; }
    void prepare(const Solver &sim, std::vector<Link> tethers, int w) {
        width=w;
        links=std::move(tethers);
#if EZCLOTH_PACKED_SSE
        groups.clear();
        pins.clear();
        if (width<4 || links.size()<4 || links.size()!=sim.movable.size() || sim.aligned.empty()
            || !sim.stretch.empty() || !sim.bend.empty() || !sim.distance_springs.empty()) return;
        for (Vec f : sim.forces) if (f.x || f.y || f.z) return;
        for (size_t j=0;j<links.size();++j) {
            const Link &e=links[j];
            if (e.b!=sim.movable[j] || sim.inv_mass[e.a] || sim.inv_mass[e.b]!=sim.inv_mass[links[0].b]) return;
        }
        for (int i=0;i<int(sim.current.size());++i) if (!sim.inv_mass[i]) pins.push_back(i);
        history.resize(sim.current.size());
        groups.resize((links.size()+3)/4);
        for (size_t j=0;j<groups.size();++j) {
            Group &g=groups[j];
            int refs[4];
            // Duplicate the last independent lane so the tail never reads padding.
            for (int k=0;k<4;++k) {
                refs[k]=int(std::min(4*j+k,links.size()-1));
                g.ids[k]=links[refs[k]].b;
                g.anchors[k]=links[refs[k]].a;
            }
            g.rest=btClothSimd::VectorGather4(refs,[&](int i){return links[i].rest;});
            g.rest_sq=g.rest*g.rest;
            g.stiffness=btClothSimd::VectorGather4(refs,[&](int i){return links[i].stiffness;});
        }
#endif
    }

    void step(Solver &sim, float dt, Vec gravity, const std::vector<Capsule> &shapes, int steps, int k) {
#if EZCLOTH_PACKED_SSE
        if (!sim.curve.enabled && integrate(sim,dt,gravity,shapes)) {
            if (sim.has_interactions()) sim.apply_inputs(dt);
            solve(sim);
            return;
        }
#endif
        sim.step(dt,gravity,0,shapes,1,width,steps,k);
        project_tethers(sim,links);
    }
};
} // namespace ez
#undef EZCLOTH_PACKED_SSE
