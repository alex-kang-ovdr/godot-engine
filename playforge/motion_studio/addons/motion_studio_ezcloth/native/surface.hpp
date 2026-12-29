#pragma once
#include "solver.hpp"
#include <algorithm>
#include <array>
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
    std::vector<int32_t> tri_indices;
    std::vector<Vec> rest_pos;
    std::vector<std::array<int, 4>> bend_quads;
    std::vector<Vec> targets, offsets;
    // Optional independent DistanceSpring centres. Pins and volume keep their original drivers.
    std::vector<Vec> distance_targets;
    const std::vector<Vec> &centres() const { return distance_targets.empty() ? targets : distance_targets; }
    std::vector<float> weights, travel;
    std::vector<float> reference_pose_mask;
    bool weighted_travel=false;
    std::vector<int> reference_pose_active;
    float radius = 1, slack = .04f;

    void add_bend(int a, int b, int c, int d, float stiffness) {
        const auto &p = rest_pos.empty() ? sim.current : rest_pos;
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

    void rebuild_springs(float standard_k, float stretch_k, float bend_k,
                         bool enable_reference_pose, float reference_pose_k, float reference_pose_max_cm,
                         float normal_k, float min_normal_cm, float max_normal_cm) {
        sim.standard.clear();
        sim.stretch.clear();
        sim.bend.clear();
        sim.distance_springs.clear();
        const auto &p = rest_pos;
        const auto &m = sim.inv_mass;
        if (standard_k > 0.f) {
            for (const Edge &e : edges) {
                sim.standard.push_back({e.a, e.b, e.rest, standard_k});
            }
        }
        if (stretch_k > 0.f) {
            std::vector<int> pins;
            for (int i = 0; i < int(p.size()); ++i) if (!m[i]) pins.push_back(i);
            if (!pins.empty()) {
                for (int i = 0; i < int(p.size()); ++i) if (m[i]) {
                    int anchor = pins[0];
                    float dist = dot(p[i] - p[anchor], p[i] - p[anchor]);
                    for (int j : pins) {
                        const Vec dj = p[i] - p[j];
                        const float sq = dot(dj, dj);
                        if (sq < dist) { dist = sq; anchor = j; }
                    }
                    sim.stretch.push_back({anchor, i, std::sqrt(dist) * (1.f + slack), stretch_k});
                }
            }
        }
        if (bend_k > 0.f) {
            for (const auto &q : bend_quads) {
                add_bend(q[0], q[1], q[2], q[3], bend_k);
            }
        }
        reference_pose_active.clear();
        // Free sheets and standalone spring plans have no authored travel.
        const int travel_count = int(std::min(p.size(), travel.size()));
        for (int i = 0; i < travel_count; ++i) {
            if (m[i] <= 0.f || (!weighted_travel && travel[i] <= 0.f)) continue;
            const float dw = (i < int(reference_pose_mask.size())) ? reference_pose_mask[i] : 1.f;
            if (dw > 0.f) reference_pose_active.push_back(i);
        }
        if (enable_reference_pose) {
            const bool normal_in_range = max_normal_cm >= -5.f || min_normal_cm >= -5.f;
            for (int i = 0; i < int(p.size()); ++i) {
                if (m[i] <= 0.f) continue;
                const float dw = (i < int(reference_pose_mask.size())) ? reference_pose_mask[i] : 1.f;
                if (dw <= 0.f) continue;
                const float max_d = reference_pose_max_cm >= 0.f && i < travel_count ? std::min(reference_pose_max_cm, travel[i]) : -1.f;
                const float eff_dk = reference_pose_k * dw;
                const float eff_nk = normal_k * dw;
                const bool sphere_active = max_d >= 0.f && eff_dk > 0.f;
                const bool normal_active = eff_nk > 0.f && normal_in_range;
                if (!sphere_active && !normal_active) continue;
                sim.distance_springs.push_back({i, max_d, eff_dk, min_normal_cm, max_normal_cm, eff_nk});
            }
        }
    }

    void compute_target_normals() {
        const size_t n = targets.size();
        sim.shape = targets;
        sim.normals.assign(n, Vec{0.f, 0.f, 0.f});
        for (size_t k = 0; k + 2 < tri_indices.size(); k += 3) {
            const int a = tri_indices[k], b = tri_indices[k + 1], c = tri_indices[k + 2];
            const Vec e1 = targets[b] - targets[a];
            const Vec e2 = targets[c] - targets[a];
            const Vec fn{e1.y * e2.z - e1.z * e2.y, e1.z * e2.x - e1.x * e2.z, e1.x * e2.y - e1.y * e2.x};
            sim.normals[a] += fn;
            sim.normals[b] += fn;
            sim.normals[c] += fn;
        }
        for (size_t i = 0; i < n; ++i) {
            const float sq = dot(sim.normals[i], sim.normals[i]);
            if (sq > 1.e-12f) sim.normals[i] = sim.normals[i] * (1.f / std::sqrt(sq));
            else sim.normals[i] = Vec{0.f, 1.f, 0.f};
        }
    }

    bool topology(const int32_t *index, int count, float standard, float stretch, float bend, bool allow_fixed=false) {
        std::map<std::pair<int,int>, int> opposite;
        const auto &p = sim.current;
        const auto &m = sim.inv_mass;
        rest_pos = p;
        tri_indices.assign(index, index + count);
        bend_quads.clear();
        edges.clear();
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
                    bend_quads.push_back({c, d, a, b});
                    d=-1;
                    continue;
                }
                if (m[a]+m[b]==0) continue;
                float rest = length(p[b]-p[a]);
                if (rest < 1.e-6f) return false;
                edges.push_back({a,b,m[a]/(m[a]+m[b]),rest,rest});
            }
        }
        rebuild_springs(standard, stretch, bend, false, 0.f, -1.f, 0.f, -10.f, -10.f);
        offsets.resize(p.size());
        targets = p;
        return !edges.empty() || (allow_fixed && std::none_of(m.begin(),m.end(),[](float w){return w>0.f;}));
    }

    // XPBD compliance-weighted substeps with standard/stretch/bend/reference pose/contacts.
    void step_xpbd(float dt, Vec gravity, float damping, const std::vector<Capsule> &colliders, int substeps) {
        auto &x = sim.current;
        auto &prev = sim.previous;
        const auto &m = sim.inv_mass;
        const int n = static_cast<int>(x.size());
        if (dt <= 1.e-6f || n == 0) return;
        const int s_count = std::max(1, substeps);
        const float sdt = dt / static_cast<float>(s_count);
        const float damp_k = 1.f - std::clamp(damping, 0.f, 1.f);
        const float inv_sdt2 = 1.f / (sdt * sdt);

        std::vector<Vec> vel(n);
        std::vector<Vec> saved(n);
        for (int i = 0; i < n; ++i) vel[i] = (x[i] - prev[i]) * (1.f / dt);

        for (int k = 0; k < s_count; ++k) {
            for (int i = 0; i < n; ++i) {
                saved[i] = x[i];
                if (m[i] <= 0.f) continue;
                x[i] += vel[i] * (sdt * damp_k) + gravity * (sdt * sdt);
            }
            if (sim.has_interactions()) sim.apply_inputs(sdt);
            for (const Link &link : sim.standard) {
                const float wa = m[link.a], wb = m[link.b];
                if (wa + wb <= 0.f) continue;
                const Vec d = x[link.b] - x[link.a];
                const float sq = dot(d, d);
                if (sq < 1.e-12f) continue;
                const float len = std::sqrt(sq);
                const float base = link.rest * sim.standard_rest_scale();
                const float stiffness = sim.curve.enabled && base > 1.e-8f && len > base
                    ? sim.curve.tension(len,base) : link.stiffness;
                if (stiffness <= 0 && sim.curve.enabled) continue;
                const float kk = std::clamp(stiffness, 0.005f, 1.f);
                const float alpha = ((1.f - kk) / kk) * 0.025f;
                const float w_sum = wa + wb + alpha * inv_sdt2;
                const float corr = (len - link.rest * sim.standard_rest_scale()) / (len * w_sum);
                if (wa > 0.f) x[link.a] += d * (corr * wa);
                if (wb > 0.f) x[link.b] -= d * (corr * wb);
            }
            for (int pass=0; pass<sim.stretch_iterations; ++pass) {
                for (const Link &link : sim.stretch) {
                    const float wb = m[link.b];
                    if (wb <= 0.f) continue;
                    const Vec d = x[link.b] - x[link.a];
                    const float sq = dot(d, d);
                    if (link.rest >= 0.f && sq <= link.rest * link.rest) continue;
                    const float len = std::sqrt(sq);
                    const float corr = (len - link.rest) * std::clamp(link.stiffness, 0.f, 1.f) * 0.35f;
                    x[link.b] -= d * (corr / len);
                }
            }
            for (int pass=0; pass<sim.bend_iterations; ++pass) {
                for (const Bend &quad : sim.bend) {
                    Vec delta{};
                    for (int j = 0; j < 4; ++j) delta += x[quad.ids[j]] * quad.weights[j];
                    for (int j = 0; j < 4; ++j) {
                        const int i = quad.ids[j];
                        if (m[i] > 0.f) x[i] += delta * (quad.factors[j] * 0.28f);
                    }
                }
            }
            if (!sim.distance_springs.empty()) {
                for (int pass=0; pass<sim.distance_iterations; ++pass) {
                    for (const DistanceSpring &limit : sim.distance_springs) {
                        if (m[limit.ParticleIndex] <= 0.f) continue;
                        const int index = 0;
                        btCloth::Spring::TBatch<float, DistanceSpring, Vec> batch{&limit, &index, x.data()};
                        batch.SolveDistance(prev.data(), sim.shape.data(), sim.normals.data(), 1.f, true);
                    }
                }
            }
            sim.project_volume(targets);
            sim.project_contacts(colliders, sdt, 1);
            // XPBD 충돌 보정 직후 레이어 분리 제약을 적용해 다중 층 관통을 방지한다.
            sim.solve_layered(k == s_count - 1);
            for (int i = 0; i < n; ++i) {
                if (m[i] <= 0.f) { x[i] = targets[i]; vel[i] = Vec{}; continue; }
                vel[i] = (x[i] - saved[i]) * (1.f / sdt);
            }
        }
        for (int i = 0; i < n; ++i) {
            prev[i] = (m[i] > 0.f) ? (x[i] - vel[i] * dt) : x[i];
        }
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
                if (!sim.inv_mass[i]) continue;
                // 충돌 비활성화된 파티클은 캡슐 접촉 평면 투영에서 제외해 뿌리 씹힘·되돌림을 차단한다.
                if (sim.collision_enabled.size()==p.size() && sim.collision_enabled[i]==0) continue;
                const bool unmasked_tip = !reference_pose_mask.empty() && i < int(reference_pose_mask.size()) && reference_pose_mask[i] <= 0.f;
                const float reach_d = (unmasked_tip || (weighted_travel && reference_pose_mask[i]<1.f)) ? std::max(travel[i], 200.f) : travel[i];
                if (bounds.Reject(targets[i], reach_d + radius)) continue;
                Vec hit, normal;
                float gap;
                btCloth::CapsuleContactPrecomputed(s.a,s.b,axis,sq>1.e-8f ? 1/sq : 0.f,
                    s.ra,s.rb,sq,taper,degenerate,targets[i],0.f,hit,normal,gap);
                if (gap <= reach_d + radius)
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
                if (sim.inv_mass[e.a]) offsets[e.a]+=fix*(sim.inv_mass[e.b] ? e.share : 1.f);
                if (sim.inv_mass[e.b]) offsets[e.b]-=fix*(sim.inv_mass[e.a] ? 1-e.share : 1.f);
                changed=true;
            }
            for (const auto &pl : planes) {
                float depth=pl.bound-dot(offsets[pl.i],pl.normal);
                if (depth>0) { offsets[pl.i]+=pl.normal*depth; changed=true; }
            }
            if (!distance_targets.empty()) {
                for (int pass=0;pass<sim.distance_iterations;++pass) {
                    for (int i : reference_pose_active) {
                        if (!sim.inv_mass[i]) continue;
                        const Vec delta=offsets[i]+(targets[i]-distance_targets[i]);
                        const float sq=dot(delta,delta);
                        if (sq>travel[i]*travel[i]) {
                            const float strength=weighted_travel ? reference_pose_mask[i] : 1.f;
                            offsets[i]+=delta*((travel[i]/std::sqrt(sq)-1.f)*strength);
                            changed=true;
                        }
                    }
                }
            } else if (reference_pose_mask.empty()) {
                for (int i=0; i<int(p.size()); ++i) {
                    if (!sim.inv_mass[i] || travel[i] <= 0.f) continue;
                    float sq=dot(offsets[i],offsets[i]);
                    if (sq>travel[i]*travel[i]) {
                        offsets[i]=offsets[i]*(travel[i]/std::sqrt(sq));
                        changed=true;
                    }
                }
            } else {
                // A hard radius is idempotent. Weighted limits need each pass
                // even when the reference uses the ordinary pose targets.
                const int repeats=weighted_travel ? sim.distance_iterations : 1;
                for (int repeat=0; repeat<repeats; ++repeat) for (int i : reference_pose_active) {
                    float sq=dot(offsets[i],offsets[i]);
                    if (sq>travel[i]*travel[i]) {
                        const float scale=travel[i]/std::sqrt(sq);
                        offsets[i]=offsets[i]*(weighted_travel ? 1.f+reference_pose_mask[i]*(scale-1.f) : scale);
                        changed=true;
                    }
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
        // Phase O+Q 변형률 블렌드 이후에도 레이어 역전이 발생하지 않도록 최종 보정한다.
        if (!sim.layered.empty() || !sim.external_layered.empty()) {
            sim.solve_layered(true);
        }
    }
};
} // namespace ez
