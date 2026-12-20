#pragma once
#include "solver.hpp"
#include <algorithm>
#include <cmath>
#include <map>

namespace ez {

inline float length(Vec x) { return std::sqrt(dot(x,x)); }
inline float area(Vec a, Vec b, Vec c) {
    const Vec u = a-c, v = b-c;
    return std::max(1.e-7f, length({u.y*v.z-u.z*v.y, u.z*v.x-u.x*v.z, u.x*v.y-u.y*v.x}));
}

// Godot passes indexed triangles. Store each edge once, and build the UE
// four-particle bend stencil when the second adjacent triangle arrives.
struct Surface {
    Solver sim;
    struct Edge { int a,b; float share, rest, limit; };
    struct Plane { int i; Vec normal; float bound, room; };
    std::vector<Edge> edges;
    std::vector<Plane> planes;
    std::vector<Vec> targets, offsets;
    std::vector<float> weights, travel;
    float radius = 1, slack = .04f;

    void add_bend(int a, int b, int c, int d, float stiffness) {
        const auto &p = sim.current;
        const auto &m = sim.inv_mass;
        float sum = m[a]+m[b]+m[c]+m[d];
        if (sum <= 0 || stiffness <= 0) return;
        float na = area(p[a],p[c],p[d]), nb = area(p[b],p[d],p[c]);
        float nc = area(p[c],p[b],p[a]), nd = area(p[d],p[a],p[b]);
        Bend link{{a,b,c,d}, {nb/(na+nb),na/(na+nb),-nd/(nc+nd),-nc/(nc+nd)}, {}};
        for (int k=0; k<4; ++k)
            link.factors[k] = link.weights[k] * m[link.ids[k]] * (-4*stiffness/sum);
        sim.bend.push_back(link);
    }

    bool topology(const int32_t *index, int count, float standard, float stretch, float bend) {
        std::map<std::pair<int,int>, int> opposite;
        const auto &p = sim.current;
        const auto &m = sim.inv_mass;
        for (int i=0; i<count; i+=3) {
            for (int k=0; k<3; ++k) {
                int a=index[i+k], b=index[i+(k+1)%3], c=index[i+(k+2)%3];
                if (a==b || a<0 || a>=int(p.size()) || b<0 || b>=int(p.size()) ||
                        c<0 || c>=int(p.size()) || c==a || c==b) return false;
                if (a>b) std::swap(a,b);
                auto entry = opposite.emplace(std::make_pair(a,b), c);
                if (!entry.second) {
                    int &d = entry.first->second;
                    if (d<0 || c==d) return false;
                    add_bend(c,d,a,b,bend);
                    d=-1;
                    continue;
                }
                if (m[a]+m[b]==0) continue;
                float rest = length(p[b]-p[a]);
                if (rest < 1.e-6f) return false;
                edges.push_back({a,b,m[a]/(m[a]+m[b]),rest,rest});
                if (standard>0) sim.standard.push_back({a,b,rest,standard});
            }
        }
        // Long range, one-sided tethers use the closest pinned particle.
        if (stretch>0) {
            std::vector<int> pins;
            for (int i=0; i<int(p.size()); ++i) if (!m[i]) pins.push_back(i);
            for (int i=0; i<int(p.size()); ++i) if (m[i] && !pins.empty()) {
                int anchor = pins[0];
                float dist = dot(p[i]-p[anchor],p[i]-p[anchor]);
                for (int j : pins) {
                    float sq = dot(p[i]-p[j],p[i]-p[j]);
                    if (sq<dist) { dist=sq; anchor=j; }
                }
                sim.stretch.push_back({anchor,i,std::sqrt(dist)*(1+slack),stretch});
            }
        }
        offsets.resize(p.size());
        targets = p;
        return !edges.empty();
    }

    // Keep all rail columns together. Translating the history by the same
    // correction preserves velocity at the end of the substep sequence.
    void constrain_rail(int width) {
        for (int i=width; i<int(targets.size()); i+=width) {
            Vec span{}, bind{};
            for (int j=i; j<i+width; ++j) {
                span+=sim.current[j]-sim.current[j-width];
                bind+=targets[j]-targets[j-width];
            }
            float limit=length(bind)*(1+slack);
            float size=length(span);
            if (size<=limit) continue;
            Vec correction=span*((limit/size-1)/width);
            for (int j=i; j<i+width; ++j) {
                sim.current[j]+=correction;
                sim.previous[j]+=correction;
            }
        }
    }

    // MotionStudioCloth Phase O+Q. The reference pose is the feasible origin
    // for ray trimming and the final strain blend. All distances here are cm.
    void project(const std::vector<Capsule> &shapes, bool stretch) {
        auto &p = sim.current;
        auto &prev = sim.previous;
        planes.clear();
        for (int i=0; i<int(p.size()); ++i) offsets[i] = p[i]-targets[i];
        for (auto &s : shapes) {
            Vec axis = s.b-s.a;
            float sq = dot(axis,axis), dr=s.rb-s.ra;
            bool degenerate = sq<=dr*dr+1.e-8f;
            float taper = degenerate ? 0.f : dr/std::sqrt(sq*(sq-dr*dr));
            btCloth::FContactBounds bounds(s.a,s.b,std::max(s.ra,s.rb));
            for (int i=0; i<int(p.size()); ++i) {
                if (!sim.inv_mass[i] || bounds.Reject(targets[i],travel[i]+radius)) continue;
                Vec hit, normal;
                float gap;
                btCloth::CapsuleContactPrecomputed(s.a,s.b,axis,sq>1.e-8f ? 1/sq : 0.f,
                    s.ra,s.rb,sq,taper,degenerate,targets[i],0.f,hit,normal,gap);
                if (gap<=travel[i]+radius)
                    planes.push_back({i,normal,std::min(0.f,radius-gap),std::max(0.f,gap)});
            }
        }
        if (stretch) for (auto &e : edges) {
            e.rest=length(targets[e.b]-targets[e.a]);
            e.limit=e.rest*(1+slack)+.05f;
        }
        for (int pass=0; pass<4; ++pass) {
            bool changed=false;
            if (stretch) for (const auto &e : edges) {
                Vec dir=(targets[e.b]-targets[e.a])+offsets[e.b]-offsets[e.a];
                float sq=dot(dir,dir);
                if (sq<=e.limit*e.limit) continue;
                Vec fix=dir*(1-e.limit/std::sqrt(sq));
                offsets[e.a]+=fix*e.share;
                offsets[e.b]-=fix*(1-e.share);
                changed=true;
            }
            for (const auto &pl : planes) {
                float depth=pl.bound-dot(offsets[pl.i],pl.normal);
                if (depth>0) { offsets[pl.i]+=pl.normal*depth; changed=true; }
            }
            for (int i=0; i<int(p.size()); ++i) {
                float sq=dot(offsets[i],offsets[i]);
                if (sq>travel[i]*travel[i]) {
                    offsets[i]=offsets[i]*(travel[i]/std::sqrt(sq));
                    changed=true;
                }
            }
            if (!changed) break;
        }
        for (const auto &pl : planes) {
            float approach=-dot(offsets[pl.i],pl.normal);
            if (approach>pl.room+1.e-8f)
                offsets[pl.i]=offsets[pl.i]*(pl.room/approach);
        }
        float blend=1;
        if (stretch) for (const auto &e : edges) {
            Vec d=(targets[e.b]-targets[e.a])+offsets[e.b]-offsets[e.a];
            float sq=dot(d,d);
            if (sq>e.limit*e.limit)
                blend=std::min(blend,(slack*e.rest+.25f)/(std::sqrt(sq)-e.rest));
        }
        for (int i=0; i<int(p.size()); ++i) {
            Vec result=targets[i]+offsets[i]*blend;
            Vec diff=p[i]-result, v=p[i]-prev[i];
            float sq=dot(diff,diff), dv=dot(v,diff);
            if (sq>=1.e-8f && dv>0) v-=diff*(dv/sq);
            prev[i]=result-v;
            p[i]=result;
        }
    }
};
} // namespace ez
