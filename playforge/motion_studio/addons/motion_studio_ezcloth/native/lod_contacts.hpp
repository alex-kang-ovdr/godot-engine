#pragma once
#include "hull_contact.hpp"
#include "solver.hpp"
#include <chrono>

namespace ez {
// The same post-constraint contact schedule is used for all explicit LODs.
// Unassigned (-1) assets keep the backend's original contact schedule.
struct LodContacts {
    static int particle_count(const Solver &sim) { return int(sim.collidable.size()); }
    int level=-1;
    bool triangles=false, measure=false;
    std::vector<Capsule> reference;
    std::vector<int> indices;
    hull::Hull proxy;
    hull::Stats stats;
    double contact_us=0, penetration=0, gap=0;
    int samples=0;
    uint64_t serial=0;

    void set_level(int l) {
        if (level==l) return;
        level=l;
        if (l>=0 && l<3) {
            // Continuous support of the two end balls. No skin vertex reads.
            proxy.build({{0,0,0}},l==0?hull::Kind::Kd64:l==1?hull::Kind::Kd32:hull::Kind::Kd16);
        }
    }
    static hull::Vec3 v(Vec p) { return {p.x,p.y,p.z}; }
    static Vec vec(hull::Vec3 p) { return {p.x,p.y,p.z}; }
    void fit(const Capsule &c) {
        auto a=v(c.a), b=v(c.b);
        for (auto &p:proxy.planes)
            p.offset=std::max(hull::dot(p.normal,a)+c.ra,hull::dot(p.normal,b)+c.rb);
        proxy.bounds.min={std::min(a.x-c.ra,b.x-c.rb),std::min(a.y-c.ra,b.y-c.rb),std::min(a.z-c.ra,b.z-c.rb)};
        proxy.bounds.max={std::max(a.x+c.ra,b.x+c.rb),std::max(a.y+c.ra,b.y+c.rb),std::max(a.z+c.ra,b.z+c.rb)};
    }
    static float distance(Vec p,const Capsule &c,Vec &normal) {
        const Vec axis=c.b-c.a;
        float len=std::sqrt(dot(axis,axis)), dr=c.rb-c.ra;
        float t=dr>0?1.f:0.f;
        if (len>std::abs(dr)+1.e-7f) {
            Vec along=axis*(1.f/len), d=p-c.a;
            float axial=dot(d,along);
            float perp=std::sqrt(std::max(0.f,dot(d,d)-axial*axial));
            t=std::clamp((axial+dr*perp/std::sqrt(len*len-dr*dr))/len,0.f,1.f);
        }
        Vec diff=p-(c.a+axis*t);
        float r=std::sqrt(dot(diff,diff));
        normal=r>1.e-7f?diff*(1.f/r):Vec{1,0,0};
        return r-(c.ra+t*dr);
    }
    Vec correction(Vec p,Vec prev,float pad,const Capsule &c,bool simple) {
        if (simple) {
            Vec normal;
            float depth=pad-distance(p,c,normal);
            if (depth<=0) return {};
            ++stats.contacts;
            return normal*depth;
        }
        auto q=v(p);
        if (!hull::project_sphere(q,v(prev),pad,proxy,0,&stats)) return {};
        return vec(q)-p;
    }
    void begin() {
        ++serial;
        stats={}; contact_us=penetration=gap=0; samples=0;
    }
    void project(Solver &sim,float pad,float units) {
        if (level<0 || level==4) return;
        for (const auto &c:reference) {
            // Keep oversized ground proxies analytic even at high detail.
            const bool simple=level==3 || std::max(c.ra,c.rb)>5*units;
            if (!simple) fit(c);
            for (int i:sim.collidable) {
                Vec d=correction(sim.current[i],sim.previous[i],pad,c,simple);
                if (dot(d,d)>0) sim.mark_contact(i);
                sim.current[i]+=d;
                sim.previous[i]+=d;
            }
            if (!triangles) continue;
            for (size_t k=0;k<indices.size();k+=3) {
                Vec p{},old{};
                float w=0;
                for (int j=0;j<3;j++) {
                    int i=indices[k+j];
                    p+=sim.current[i]; old+=sim.previous[i];
                    if (sim.collision_enabled.empty() || sim.collision_enabled[i]) w+=sim.inv_mass[i];
                }
                if (w<=0) continue;
                Vec d=correction(p*(1.f/3),old*(1.f/3),pad,c,simple);
                for (int j=0;j<3;j++) {
                    int i=indices[k+j];
                    if (!sim.collision_enabled.empty() && !sim.collision_enabled[i]) continue;
                    Vec offset=d*(3*sim.inv_mass[i]/w);
                    if (dot(offset,offset)>0) sim.mark_contact(i);
                    sim.current[i]+=offset; sim.previous[i]+=offset;
                }
            }
        }
    }
    // Independent of chosen shape; excluded from solver and collision timers.
    void audit(const Solver &sim,float pad,float units) {
        if (!measure || reference.empty()) return;
        auto sample=[&](Vec p) {
            float nearest=INFINITY;
            Vec normal;
            for (const auto &c:reference)
                nearest=std::min(nearest,distance(p,c,normal)-pad);
            const double mm=double(nearest)*1000/units;
            penetration=std::max(penetration,-mm);
            gap+=std::max(0.,mm);
            ++samples;
        };
        for (int i:sim.collidable) sample(sim.current[i]);
        for (size_t k=0;k<indices.size();k+=3) {
            int a=indices[k],b=indices[k+1],c=indices[k+2];
            if (sim.inv_mass[a]+sim.inv_mass[b]+sim.inv_mass[c]>0)
                sample((sim.current[a]+sim.current[b]+sim.current[c])*(1.f/3));
        }
    }
};
} // namespace ez
