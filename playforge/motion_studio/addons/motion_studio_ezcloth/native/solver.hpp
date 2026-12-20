#pragma once

#include <algorithm>
#include <cmath>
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
struct Distance {
    int ParticleIndex;
    float MaxDistance, Stiffness;
    float MinNormalDistance = -10, MaxNormalDistance = -10, NormalStiffness = 0;
};

class Solver {
    friend class FreeSheet;
    friend class TenSubsteps;
    friend class TenProfile;
    struct Particle { float Mass, InverseMass, Radius, Friction; };
    struct Pair { int ParticleA, ParticleB; float StiffnessA, StiffnessB; };
    std::vector<Particle> particles;
    std::vector<int> movable;
    std::vector<Pair> pairs;
    std::vector<float> rests;
#if EZCLOTH_PACKED_STANDARD
    struct alignas(16) Position4 { float x, y, z, pad; };
    std::vector<Position4> aligned;
    btCloth::SpringFast::FStandardPackedPlan plan;
#endif

    void solve_standard(int width, int passes) {
        if (pairs.empty()) return;
#if EZCLOTH_PACKED_STANDARD
        if (width >= 4 && !aligned.empty()) {
            for (size_t i = 0; i < current.size(); ++i) {
                const Vec v = current[i];
                aligned[i] = {v.x, v.y, v.z, 0};
            }
            btCloth::SpringFast::SolveStandardFast(plan, aligned.data(), passes,
                stretch_limit, compression_limit, 1, 1, width);
            for (int i : movable) current[i] = {aligned[i].x, aligned[i].y, aligned[i].z};
            return;
        }
#endif
        btCloth::Spring::Run(width, btCloth::Spring::FPlan{}, pairs.data(),
            static_cast<int>(pairs.size()), current.data(), passes, [&](const auto &batch) {
                batch.SolveStandard(rests.data(), stretch_limit, compression_limit);
            });
    }

    void solve_springs(int width, int passes, float weight, bool last_step) {
        solve_standard(width, passes);
        // Phase P: skip slack links before evaluating the square root.
        // All positions and distances here use the archive's centimetres.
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
        for (const Bend &quad : bend) {
            Vec delta{};
            for (int j = 0; j < 4; ++j) delta += current[quad.ids[j]] * quad.weights[j];
            // Keep all four sequential writes, including repeated indices.
            for (int j = 0; j < 4; ++j) {
                const int i = quad.ids[j];
                if (inv_mass[i]) current[i] += delta * (quad.factors[j] * weight);
            }
        }
        if (!last_step) return;
        for (const Distance &limit : distance) {
            if (!inv_mass[limit.ParticleIndex]) continue;
            const int index = 0;
            btCloth::Spring::TBatch<float, Distance, Vec> batch{&limit, &index, current.data()};
            batch.SolveDistance(previous.data(), shape.data(), normals.data(), 1.f, false);
        }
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
                solve_contact(current[i], previous[i], point, normal, velocity, dt, p, band, gap, tapered);
            }
        };
        const auto &ids = subset ? *subset : movable;
        btCloth::SolveCandidates(bounds, width, ids.data(), static_cast<int>(ids.size()),
            current.data(), previous.data(), particles.data(), center, angular, c.velocity, dt, project, single);
    }

public:
    std::vector<Vec> current, previous, forces, shape, normals;
    std::vector<float> inv_mass;
    std::vector<Link> standard, stretch;
    std::vector<Bend> bend;
    std::vector<Distance> distance;
    float stretch_limit = 1, compression_limit = 1;

    // Rebuild whenever topology, mass, or structural parameters change.
    void prepare(float radius, float friction) {
        const auto count = current.size();
        if (previous.size() != count) previous = current;
        forces.resize(count);
        inv_mass.resize(count, 1);
        if (!distance.empty()) {
            if (shape.size() != count) shape = current;
            normals.resize(count);
        }
        particles.resize(count);
        movable.clear();
        for (size_t i = 0; i < count; ++i) {
            const float w = inv_mass[i];
            particles[i] = {w > 0 ? 1.f / w : 0, w, radius, friction};
            if (w > 0) movable.push_back(static_cast<int>(i));
        }
        pairs.clear();
        rests.clear();
        for (const Link &link : standard) {
            const float a = inv_mass[link.a], b = inv_mass[link.b];
            if (a + b <= 0 || link.a == link.b) continue;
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

    void project_contacts(const std::vector<Capsule> &colliders, float dt, int width) {
        for (const Capsule &c : colliders) collide(c, dt, width);
    }

    // UClothSimulator advances collisions before Verlet. The bridge applies
    // its final deformation limits only after all substeps. SlowMotionFactor
    // is 1 in MotionStudioCloth, and Standard ignores the stepping weight.
    void step(float dt, Vec gravity, float damping, const std::vector<Capsule> &colliders,
              int iterations, int width, int substeps = 1, int step_index = 0) {
        if (dt <= 0 || movable.empty()) return;
        project_contacts(colliders, dt, width);
        btCloth::Integrate(width, movable.data(), static_cast<int>(movable.size()),
            current.data(), previous.data(), forces.data(), particles.data(), gravity,
            1.f - std::clamp(damping, 0.f, 1.f), dt * dt);
        const float weight = std::pow(float(std::max(1, substeps)), -1.725f) * .05f;
        solve_springs(width, std::max(1, iterations), weight, step_index == substeps - 1);
    }
};

} // namespace ez
#undef EZCLOTH_PACKED_STANDARD
