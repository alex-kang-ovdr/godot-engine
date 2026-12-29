#pragma once
#include <limits>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <vector>

// Standalone headers from the patched ProceduralCloth Public/btCloth directory.
#include <btClothSolver.h>
#include <btClothSpringSolver.h>

// The archived MSVC intrinsics use runtime CPU dispatch. clang-cl additionally
// needs AVX2/FMA enabled at compile time for those functions, so keep its
// baseline builds on the generic spring path.
#if !(defined(__clang__) && defined(_MSC_VER)) || (defined(__AVX2__) && defined(__FMA__))
#include <btClothSpringFast.h>
#define EZCLOTH_PACKED_STANDARD 1
#else
#define EZCLOTH_PACKED_STANDARD 0
#endif

namespace ez {

struct Vec {
    float x = 0, y = 0, z = 0;
    float &operator[](int i) { return i == 0 ? x : (i == 1 ? y : z); }
    float operator[](int i) const { return i == 0 ? x : (i == 1 ? y : z); }
    Vec operator+(Vec v) const { return {x + v.x, y + v.y, z + v.z}; }
    Vec operator-(Vec v) const { return {x - v.x, y - v.y, z - v.z}; }
    Vec operator*(float k) const { return {x * k, y * k, z * k}; }
    Vec operator/(float k) const { return {x / k, y / k, z / k}; }
    Vec &operator+=(Vec v) { return *this = *this + v; }
    Vec &operator-=(Vec v) { return *this = *this - v; }
};
static_assert(sizeof(Vec) == 3 * sizeof(float), "btCloth needs packed XYZ");

inline float dot(Vec a, Vec b) { return btCloth::Dot(a, b); }

struct Capsule {
    Vec a, b;
    float ra, rb;
    Vec velocity;
};
struct Link {
    int a, b;
    float rest, stiffness;
};
struct Bend {
    int ids[4];
    float weights[4], factors[4];
};
struct DistanceSpring {
    int ParticleIndex;
    float MaxDistance, Stiffness;
    float MinNormalDistance = -10, MaxNormalDistance = -10, NormalStiffness = 0;
};

// LayeredSpring(단방향/질량 가중 법선 분리 제약 및 중립면 투영) 헤더 포함.
#include "layered.hpp"
#include "soft_volume.hpp"

struct StretchCurve {
    bool enabled = false;
    float start = .05f, end = .2f, low = .2f, high = .9f;
    float max_strain = 0;

    float tension(float len, float rest) {
        const float strain = len / rest - 1.f;
        max_strain = std::max(max_strain, strain);
        const float t = std::clamp((strain - start) / (end - start), 0.f, 1.f);
        return low + (high - low) * (t*t*(3.f-2.f*t));
    }
};

class Solver {
    friend struct LodContacts;
    friend class FreeSheet;
    friend class PackedSubsteps;
    friend class ConstraintProfile;
    struct Particle { float Mass, InverseMass, Radius, Friction; };
    struct Pair { int ParticleA, ParticleB; float StiffnessA, StiffnessB; };
    std::vector<Particle> particles;
    std::vector<float> dry_inv_mass;
    float mass_scale = 1.f;
    float standard_scale = 1.f;
    std::vector<int> movable;
    // 충돌 검사가 활성화된 이동 입자 인덱스 목록 (collision_enabled 마스크 반영).
    std::vector<int> collidable;
    std::vector<Pair> pairs;
    std::vector<float> rests;
#if EZCLOTH_PACKED_STANDARD
    struct alignas(16) Position4 { float x, y, z, pad; };
    std::vector<Position4> aligned;
    btCloth::SpringFast::FStandardPackedPlan plan;
#endif

    void solve_standard(int width, int passes) {
        if (pairs.empty()) return;
        passes = std::max(1, passes) * standard_iterations;
        // Optional scalar path shares the prebuilt Standard pairs. Compression
        // retains authored stiffness. Tension replaces it, keeping mass ratios.
        if (curve.enabled) {
            for (int pass=0; pass<passes; ++pass) for (size_t i=0; i<pairs.size(); ++i) {
                const auto &p = pairs[i];
                const Vec d = current[p.ParticleB] - current[p.ParticleA];
                const float sq = dot(d,d), base = rests[i] * standard_scale;
                if (sq <= 1.e-16f || base <= 1.e-8f) continue;
                const float len = std::sqrt(sq);
                const float upper = base * stretch_limit, lower = base * compression_limit;
                float factor;
                if (len < lower) factor = 1.f - lower / len;
                else if (len > upper) {
                    const float k = curve.tension(len,base);
                    factor = (1.f - upper / len) * k / (p.StiffnessA-p.StiffnessB);
                } else continue;
                current[p.ParticleA] += d * (factor * p.StiffnessA);
                current[p.ParticleB] += d * (factor * p.StiffnessB);
            }
            return;
        }
#if EZCLOTH_PACKED_STANDARD
        if (width >= 4 && !aligned.empty()) {
            for (size_t i = 0; i < current.size(); ++i) {
                const Vec v = current[i];
                aligned[i] = {v.x, v.y, v.z, 0};
            }
            btCloth::SpringFast::SolveStandardFast(plan, aligned.data(), passes,
                stretch_limit, compression_limit, standard_scale, 1, width);
            for (int i : movable) current[i] = {aligned[i].x, aligned[i].y, aligned[i].z};
            return;
        }
#endif
        btCloth::Spring::Run(width, btCloth::Spring::FPlan{}, pairs.data(),
            static_cast<int>(pairs.size()), current.data(), passes, [&](const auto &batch) {
                batch.SolveStandard(rests.data(), stretch_limit * standard_scale, compression_limit * standard_scale);
            });
    }

    void solve_springs(int width, int passes, float weight, bool last_step) {
        solve_standard(width, passes);
        // Phase P: skip slack links before evaluating the square root.
        // All positions and distances here use the archive's centimetres.
        for (int pass=0; pass<stretch_iterations; ++pass) {
            for (const Link &link : stretch) {
                if (!inv_mass[link.b]) continue;
                const Vec d = current[link.b] - current[link.a];
                const float sq = dot(d, d);
                if (link.rest >= 0 && sq <= link.rest * link.rest) continue;
                const float len = sq > 1.e-16f ? std::sqrt(sq) : FLT_MIN;
                const float error = std::clamp(len - link.rest, 0.f, 1.f);
                if (error <= 0) continue;
                current[link.b] += d * ((-error * link.stiffness * weight) / len);
            }
        }
        for (int pass=0; pass<bend_iterations; ++pass) {
            for (const Bend &quad : bend) {
                Vec delta{};
                for (int j = 0; j < 4; ++j) delta += current[quad.ids[j]] * quad.weights[j];
                // Keep all four sequential writes, including repeated indices.
                for (int j = 0; j < 4; ++j) {
                    const int i = quad.ids[j];
                    if (inv_mass[i]) current[i] += delta * (quad.factors[j] * weight);
                }
            }
        }
        // 서브스텝 중간에도 외곽/내곽 레이어 역전을 예방하기 위해 법선 분리 제약을 선적용한다.
        // 링크가 비어 있으면 내부에서 즉시 리턴하므로 오버헤드는 0이다.
        if (!last_step) {
            solve_layered(false);
            return;
        }
        for (int pass=0; pass<distance_iterations; ++pass) {
            for (const DistanceSpring &limit : distance_springs) {
                if (!inv_mass[limit.ParticleIndex]) continue;
                const int index = 0;
                btCloth::Spring::TBatch<float, DistanceSpring, Vec> batch{&limit, &index, current.data()};
                batch.SolveDistance(previous.data(), shape.data(), normals.data(), 1.f, false);
            }
        }
        // DistanceSpring 제약이 외곽 입자를 내곽 삼각형 뒤로 되돌리는 현상을 막기 위해 최종 스텝 직후 보정한다.
        solve_layered(true);
    }

    // At grazing contacts a binary friction impulse can change the next
    // step by a full stride. Keep normal separation exact and ramp only
    // the change in tangential velocity within the requested contact band.
    static void solve_contact(Vec &x, Vec &previous, Vec point, Vec normal, Vec velocity,
                              float dt, const Particle &p, float band, float gap, bool tapered) {
        float margin = 0;
        if (band > 0 && gap > -band) {
            // A point can travel several diameters along a moving surface
            // while barely closing the normal gap. Include that slip in the
            // friction ramp, bounded by the original sub-millimetre band.
            const Vec travel = velocity * dt - (x - previous);
            const float closing = dot(travel, normal);
            const Vec tangent = travel - normal * closing;
            const float slip = std::sqrt(dot(tangent, tangent));
            // Empirical onset in particle radii per step. The sum accounts
            // for both sliding and crossing a curved contact patch.
            const float sweep = slip + std::abs(closing);
            margin = std::clamp((sweep - 6.5f * p.Radius) / 32.f, 0.f, band);
            if (tapered) {
                const float approach = (closing - 4.f * p.Radius) / 64.f;
                margin = std::max(margin, std::min(band, approach));
            }
            if (gap >= margin) return;
        }
        const bool separated = band > 0 && gap >= 0;
        const Vec before = x, history = previous;
        btCloth::SolveContact(x, previous, point, normal, velocity, dt, p.Radius, p.Friction);
        if (band <= 0) return;
        const Vec correction = x - before;
        const float sq = dot(correction, correction);
        if (separated) x = before;
        if (sq < band * band || separated) {
            const float depth = separated ? -std::sqrt(sq) : std::sqrt(sq);
            const float weight = std::clamp((depth + margin) / band, 0.f, 1.f);
            if (weight < 1) previous = history + (previous - history) * weight;
        }
    }

    void collide(const Capsule &c, float dt, int width, Vec center={}, Vec angular={}, float band = 0.f,
                 const std::vector<int> *subset = nullptr) {
        using Packet = btClothSimd::FVector3x4;
        const Vec axis = c.b - c.a;
        const float sq = dot(axis, axis);
        const float inv = sq > 0 ? 1.f / sq : 0;
        const float delta = c.rb - c.ra;
        const bool tapered = c.rb >= 0 && delta != 0;
        const bool degenerate = tapered && sq <= delta * delta + 1.e-8f;
        const float taper = tapered && !degenerate ? delta / std::sqrt(sq * (sq - delta * delta)) : 0;
        const btCloth::FContactBounds bounds(c.a, c.b, std::max(c.ra, c.rb) + band);
        const auto a = Packet::Broadcast(c.a), b = Packet::Broadcast(c.b), dir = Packet::Broadcast(axis);
        const bool has_axis = !degenerate && sq > 1.e-8f;
        const auto axial_limit = btClothSimd::VectorSetFloat1(.99999f * sq);
        auto project = [&](const Packet &x, auto radius, Packet &point, Packet &normal, auto &gap) {
            if (!btCloth::CapsuleContactPrecomputed(a, b, dir, inv, c.ra, c.rb, sq,
                    taper, degenerate, x, radius, point, normal, gap)) return false;
            if (band > 0) {
                using namespace btClothSimd;
                // Recheck packets containing a grazing contact in the scalar path.
                const auto nearby = VectorMaskBits(VectorCompareGT(VectorSetFloat1(band), gap));
                if (nearby & VectorMaskBits(VectorCompareGT(gap, VectorSetFloat1(-band - 1.e-6f)))) return false;
            }
            if (!has_axis) return true;
            // Roundoff can make a centerline point appear to have an axial
            // normal, leaving it inside the capsule. Recheck ambiguous packets.
            const auto axial = btCloth::Dot(normal, dir);
            return !btClothSimd::VectorAnyGreaterThan(axial * axial, axial_limit);
        };
        auto single = [&](int i) {
            const auto &p = particles[i];
            Vec point, normal;
            float gap;
            btCloth::CapsuleContactPrecomputed(c.a, c.b, axis, inv, c.ra, c.rb, sq,
                taper, degenerate, current[i], p.Radius, point, normal, gap);
            if (gap < band) {
                if (has_axis) {
                    const float t = dot(current[i] - c.a, axis) / sq;
                    const Vec center = c.a + axis * t;
                    const Vec radial = current[i] - center;
                    if (t >= 0 && t <= 1 && dot(radial, radial) <= 1.e-10f) {
                        const float radius = c.ra + (tapered ? t * delta : 0);
                        btCloth::SphereContact(center, radius, center, p.Radius, point, normal, gap, &axis);
                        if (tapered) {
                            // The tangent of a cone has an axial component.
                            normal = normal * std::sqrt(1 - delta * delta / sq) - axis * (delta / sq);
                            point = center + normal * radius;
                        }
                    }
                }
                normal = normal * (1.f / std::sqrt(dot(normal, normal)));
                Vec velocity=btCloth::PointVelocity(point,center,angular,c.velocity);
                if (gap<=0) mark_contact(i);
                solve_contact(current[i], previous[i], point, normal, velocity, dt, p, band, gap, tapered);
            }
        };
        const auto &ids = subset ? *subset : collidable;
        if (ids.empty()) return;
        btCloth::SolveCandidates(bounds, width, ids.data(), static_cast<int>(ids.size()),
            current.data(), previous.data(), particles.data(), center, angular, c.velocity, dt, project, single);
    }

public:
    std::vector<Vec> current, previous, forces, shape, normals;
    std::vector<float> inv_mass;
    // Only touched particles pay for interaction. Targets persist across steps,
    // forces across substeps of one advance. Both are in simulation coordinates.
    struct LocalForce { int index; Vec force; };
    struct DynamicAttachment { int index; Vec target; float strength; };
    std::vector<LocalForce> local_forces;
    std::vector<DynamicAttachment> dynamic_attachments;
    bool has_interactions() const { return !local_forces.empty() || !dynamic_attachments.empty(); }
    int standard_iterations = 1;
    int volume_iterations = 1;
    int stretch_iterations = 1;
    int bend_iterations = 1;
    int distance_iterations = 1;
    void apply_inputs(float dt) {
        for (const auto &f:local_forces)
            current[f.index]+=f.force*(inv_mass[f.index]*dt*dt);
        // Project before springs and contacts, so the surrounding mesh reacts
        // in the same substep and the target cannot override collision limits.
        for (const auto &a:dynamic_attachments) {
            if (!inv_mass[a.index]) continue;
            Vec &p=current[a.index];
            const float blend=a.strength==1.f ? 1.f : 1.f-std::pow(1.f-a.strength,60.f*dt);
            p+=(a.target-p)*blend;
        }
    }
    // Union of actual contacts over the substeps of the latest advance.
    std::vector<unsigned char> contacts_this_step;
    void mark_contact(int i) {
        if (size_t(i)<contacts_this_step.size()) contacts_this_step[i]=1;
    }
    // 입자별 충돌 처리 활성 여부(0: 비활성, 1: 활성). 비어 있으면 전체 이동 입자 충돌 활성.
    std::vector<uint8_t> collision_enabled;
    std::vector<Link> standard, stretch;
    std::vector<Bend> bend;
    std::vector<DistanceSpring> distance_springs;
    // LayeredSpring 데이터: 내부 링크, 외부 시트 링크, 라이브 내곽 참조 정점 버퍼, 프레임 통계.
    std::vector<LayeredLink> layered;
    std::vector<ExternalLayeredLink> external_layered;
    std::vector<Vec> external_ref_pos;
    LayeredStats layered_stats;
    StretchCurve curve;
    SoftVolume volume;
    float volume_strength = 0;
    void project_volume(const std::vector<Vec> &targets) {
        if (volume_strength > 0) for (int i=0; i<volume_iterations; ++i)
            volume.solve(current, targets, inv_mass, volume_strength);
    }
    float stretch_limit = 1, compression_limit = 1;

    // A ribbon/panel is one solver. Uniform scaling cancels in normalized
    // Standard/Bend weights, so the packed plans and Verlet history stay valid.
    bool set_mass_scale(float scale) {
        if (!std::isfinite(scale) || scale < .01f || scale > 100.f ||
            particles.empty() || particles.size() != inv_mass.size()) return false;
        if (scale == mass_scale) return true;
        if (dry_inv_mass.empty()) dry_inv_mass = layer_mass.empty() ? inv_mass : layer_mass;
        if (dry_inv_mass.size() != inv_mass.size()) return false;
        for (int i : movable) {
            float w = dry_inv_mass[i] / scale;
            inv_mass[i] = particles[i].InverseMass = w;
            particles[i].Mass = 1.f / w;
        }
        if (!layer_mass.empty()) for (size_t i=0;i<layer_mass.size();++i) layer_mass[i]=dry_inv_mass[i]/scale;
        mass_scale = scale;
        return true;
    }
    // Override the target length without rebuilding pairs or SIMD batches.
    bool set_standard_rest_scale(float scale) {
        if (!std::isfinite(scale) || scale <= 0.f || scale > 100.f) return false;
        standard_scale = scale;
        return true;
    }
    float standard_rest_scale() const { return standard_scale; }
    // The rest-pose spring is a force. Its acceleration falls with mass.
    float scaled_pull(float pull) const { return std::min(1.f, pull / mass_scale); }
    float wind_response(float scale) const { return scale / mass_scale; }
    float particle_mass(int i) const {
        return i >= 0 && size_t(i) < particles.size() ? particles[i].Mass : 0.f;
    }

    // Rebuild whenever topology, relative masses, or structural parameters change.
    void prepare(float radius, float friction) {
        const auto count = current.size();
        if (previous.size() != count) previous = current;
        forces.resize(count);
        inv_mass.resize(count, 1);
        particles.resize(count);
        if (!collision_enabled.empty() && collision_enabled.size() != count) collision_enabled.clear();
        movable.clear();
        collidable.clear();
        for (size_t i = 0; i < count; ++i) {
            const float w = inv_mass[i];
            particles[i] = {w > 0 ? 1.f / w : 0, w, radius, friction};
            if (w > 0) {
                movable.push_back(static_cast<int>(i));
                // 충돌 마스크가 지정된 경우 활성(1)인 이동 입자만 캡슐 충돌 검사 목록에 추가한다.
                if (collision_enabled.empty() || collision_enabled[i] != 0) {
                    collidable.push_back(static_cast<int>(i));
                }
            }
        }
        // Exclude zero-stiffness / pinned-only constraints from active solver loops.
        stretch.erase(std::remove_if(stretch.begin(), stretch.end(), [&](const Link &l) {
            return l.stiffness <= 0.f || l.a == l.b || l.a < 0 || l.b < 0 ||
                   l.a >= int(count) || l.b >= int(count) || inv_mass[l.b] <= 0.f;
        }), stretch.end());
        bend.erase(std::remove_if(bend.begin(), bend.end(), [&](const Bend &q) {
            bool active = false;
            for (int j = 0; j < 4; ++j) {
                const int id = q.ids[j];
                if (id >= 0 && id < int(count) && inv_mass[id] > 0.f && std::abs(q.factors[j]) > 1.e-12f) {
                    active = true;
                    break;
                }
            }
            return !active;
        }), bend.end());
        distance_springs.erase(std::remove_if(distance_springs.begin(), distance_springs.end(), [&](const DistanceSpring &d) {
            if (d.ParticleIndex < 0 || d.ParticleIndex >= int(count) || inv_mass[d.ParticleIndex] <= 0.f) return true;
            const bool sphere_active = d.MaxDistance >= 0.f && d.Stiffness > 0.f;
            const bool normal_active = d.NormalStiffness > 0.f && (d.MaxNormalDistance >= -5.f || d.MinNormalDistance >= -5.f);
            return !sphere_active && !normal_active;
        }), distance_springs.end());
        if (!distance_springs.empty()) {
            if (shape.size() != count) shape = current;
            normals.resize(count);
        }
        // 유효하지 않거나 고정 입자만 참조하는 LayeredSpring 링크를 사전 정리한다.
        layered.erase(std::remove_if(layered.begin(), layered.end(), [&](const LayeredLink &l) {
            if (l.stiffness <= 0.f && l.max_stiffness <= 0.f) return true;
            if (l.outer < 0 || l.outer >= int(count)) return true;
            bool any_free = inv_mass[l.outer] > 0.f;
            for (int k = 0; k < 3; ++k) {
                if (l.inner[k] < 0 || l.inner[k] >= int(count)) return true;
                if (inv_mass[l.inner[k]] > 0.f) any_free = true;
            }
            return !any_free;
        }), layered.end());
        external_layered.erase(std::remove_if(external_layered.begin(), external_layered.end(), [&](const ExternalLayeredLink &l) {
            if (l.stiffness <= 0.f && l.max_stiffness <= 0.f) return true;
            if (l.outer < 0 || l.outer >= int(count) || inv_mass[l.outer] <= 0.f) return true;
            for (int k = 0; k < 3; ++k) {
                if (l.inner[k] < 0) return true;
            }
            return false;
        }), external_layered.end());
        layered_stats.internal_count = static_cast<int>(layered.size());
        layered_stats.external_count = static_cast<int>(external_layered.size());
        refresh_standard();
    }

    // Topology and spring arrays remain intact while a layer pins particles.
    // Rebuild only mass-dependent indices and the packed Standard plan.
    void refresh_standard() {
        const auto count=current.size();
        pairs.clear();
        rests.clear();
        for (const Link &link : standard) {
            const float a = inv_mass[link.a], b = inv_mass[link.b];
            if (a + b <= 0 || link.a == link.b || link.stiffness <= 0.f) continue;
            const float k = link.stiffness / (a + b);
            pairs.push_back({link.a, link.b, a * k, -b * k});
            rests.push_back(link.rest);
        }
#if EZCLOTH_PACKED_STANDARD
        aligned.clear();
        // The archived packed path uses 16-bit endpoint indices.
        if (!pairs.empty() && count <= 65536) {
            aligned.resize(count);
            btCloth::SpringFast::BuildStandardPackedPlan(pairs.data(), rests.data(),
                static_cast<int>(pairs.size()), static_cast<int>(count), plan);
        }
#endif
    }

    std::vector<float> layer_mass;
    std::vector<int> layer_counts;
    std::vector<int> sleeping;
    bool layer_sleep_mode=false;

    void refresh_layer_pressure(bool sleep) {
        if (!sleep && layer_mass.empty()) {
            layer_sleep_mode=false;
            layer_counts.clear();
            return;
        }
        layer_counts.assign(current.size(),0);
        for (const auto &link:external_layered) ++layer_counts[link.outer];
        layer_sleep_mode=sleep;
        if (layer_mass.empty()) layer_mass=inv_mass;
        bool changed=false;
        sleeping.clear();
        for (size_t i=0;i<current.size();++i) {
            const bool held=sleep && layer_counts[i] && layer_mass[i]>0;
            if (held) sleeping.push_back(int(i));
            const float w=held ? 0.f : layer_mass[i];
            if (inv_mass[i]==w) continue;
            changed=true;
            inv_mass[i]=particles[i].InverseMass=w;
            particles[i].Mass=w>0 ? 1.f/w : 0.f;
            previous[i]=current[i];
        }
        if (sleeping.empty()) layer_mass.clear();
        if (!changed) return;
        movable.clear();
        collidable.clear();
        for (size_t i=0;i<current.size();++i) if (inv_mass[i]>0) {
            movable.push_back(int(i));
            if (collision_enabled.empty() || collision_enabled[i]) collidable.push_back(int(i));
        }
        refresh_standard();
    }

    // A sleeping anchor follows its animated target subject to the live
    // minimum normal gap. It has no independent velocity or integration.
    void pose_sleeping(std::vector<Vec> &targets) {
        if (sleeping.empty()) return;
        // Reuse the same signed-normal projection as PRESS, once per frame.
        // The reference positions were already validated before publication.
        solve_layered_constraints(current,previous,layer_mass,{},external_layered,
            external_ref_pos,layered_stats,true);
        for (int i:sleeping) targets[i]=previous[i]=current[i];
    }

    int active_standard_count() const { return static_cast<int>(pairs.size()); }
    int active_stretch_count() const { return static_cast<int>(stretch.size()); }
    int active_bend_count() const { return static_cast<int>(bend.size()); }
    int active_reference_pose_count() const { return static_cast<int>(distance_springs.size()); }
    int active_layered_count() const { return static_cast<int>(layered.size() + external_layered.size()); }
    int movable_count() const { return static_cast<int>(movable.size()); }
    int active_collidable_count() const { return static_cast<int>(collidable.size()); }

    // 프레임 시작 시 LayeredSpring 누적 통계만 초기화(링크 수 정보는 유지).
    void reset_layered_stats() { layered_stats.reset_step(); }

    // LayeredSpring 법선 분리 제약 실행. 등록된 링크가 없으면 즉시 반환한다.
    void solve_layered(bool record_stats = true) {
        if (layered.empty() && (external_layered.empty() || layer_sleep_mode)) return;
        solve_layered_constraints(current, previous, inv_mass, layered, external_layered,
            external_ref_pos, layered_stats, record_stats);
    }

    void project_contacts(const std::vector<Capsule> &colliders, float dt, int width) {
        for (const Capsule &c : colliders) collide(c, dt, width);
    }

    // UClothSimulator advances collisions before Verlet. The bridge applies
    // its final deformation limits only after all substeps. The bridge has
    // already applied SlowMotionFactor to dt. Standard ignores the stepping weight.
    void step(float dt, Vec gravity, float damping, const std::vector<Capsule> &colliders,
              int iterations, int width, int substeps = 1, int step_index = 0) {
        if (dt <= 0 || movable.empty()) return;
        project_contacts(colliders, dt, width);
        btCloth::Integrate(width, movable.data(), static_cast<int>(movable.size()),
            current.data(), previous.data(), forces.data(), particles.data(), gravity,
            1.f - std::clamp(damping, 0.f, 1.f), dt * dt);
        if (has_interactions()) apply_inputs(dt);
        const float weight = std::pow(float(std::max(1, substeps)), -1.725f) * .05f;
        solve_springs(width, std::max(1, iterations), weight, step_index == substeps - 1);
    }
};

} // namespace ez
#undef EZCLOTH_PACKED_STANDARD
