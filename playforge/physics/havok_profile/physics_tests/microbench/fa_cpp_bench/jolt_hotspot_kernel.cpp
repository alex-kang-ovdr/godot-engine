// Standalone C++ physics hotspot workload mirroring Jolt Forge v7-50 profile findings:
//   1) find_aabb_overlaps()   - BroadPhase AABB pair detection (4,650 pyramid-layout boxes)
//   2) solve_contact_iso()    - Contact velocity solver inner loop (8,192 contacts x 10 iters)
//   3) batch_convex_support() - ConvexHull support search (1,024 hulls x 64 vertices x 64 rays)
// ASCII-only. Zero external deps beyond C++17 STL. Deterministic checksum output.

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

struct Aabb {
    float minX, minY, minZ;
    float maxX, maxY, maxZ;
};

struct ContactIso {
    uint32_t b1, b2;
    float effMassN, biasN, lambdaN;
    float r1xNx, r1xNy, r1xNz;
    float r2xNx, r2xNy, r2xNz;
    float nx, ny, nz;
    float invM1, invM2, invI1, invI2;
};

struct SolverBody {
    float vx, vy, vz, pad0;
    float wx, wy, wz, pad1;
};

struct Vec3 {
    float x, y, z;
};

static uint32_t xorshift32(uint32_t &s) {
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    return s;
}

static float rand01(uint32_t &s) {
    return float(xorshift32(s) & 0x00FFFFFFu) * (1.0f / 16777216.0f);
}

static uint64_t find_aabb_overlaps(const std::vector<Aabb> &boxes) {
    const size_t n = boxes.size();
    uint64_t pairs = 0;
    uint64_t hash = 0;
    for (size_t i = 0; i < n; ++i) {
        const Aabb &a = boxes[i];
        for (size_t j = i + 1; j < n; ++j) {
            const Aabb &b = boxes[j];
            if (a.maxX >= b.minX && a.minX <= b.maxX &&
                a.maxY >= b.minY && a.minY <= b.maxY &&
                a.maxZ >= b.minZ && a.minZ <= b.maxZ) {
                ++pairs;
                hash += uint64_t(i) * 1315423911ull + uint64_t(j);
            }
        }
    }
    return (pairs << 32) ^ (hash & 0xFFFFFFFFull);
}

static double solve_contact_iso(std::vector<ContactIso> &contacts, std::vector<SolverBody> &bodies, int iters) {
    for (int it = 0; it < iters; ++it) {
        for (size_t i = 0; i < contacts.size(); ++i) {
            ContactIso &c = contacts[i];
            SolverBody &b1 = bodies[c.b1];
            SolverBody &b2 = bodies[c.b2];
            const float dvx = b2.vx - b1.vx;
            const float dvy = b2.vy - b1.vy;
            const float dvz = b2.vz - b1.vz;
            const float relN =
                dvx * c.nx + dvy * c.ny + dvz * c.nz +
                b2.wx * c.r2xNx + b2.wy * c.r2xNy + b2.wz * c.r2xNz -
                (b1.wx * c.r1xNx + b1.wy * c.r1xNy + b1.wz * c.r1xNz);
            const float oldL = c.lambdaN;
            const float dL = (c.biasN - relN) * c.effMassN;
            float newL = oldL + dL;
            if (newL < 0.0f) newL = 0.0f;
            const float applied = newL - oldL;
            c.lambdaN = newL;

            const float p1 = applied * c.invM1;
            b1.vx -= c.nx * p1; b1.vy -= c.ny * p1; b1.vz -= c.nz * p1;
            const float a1 = applied * c.invI1;
            b1.wx -= c.r1xNx * a1; b1.wy -= c.r1xNy * a1; b1.wz -= c.r1xNz * a1;

            const float p2 = applied * c.invM2;
            b2.vx += c.nx * p2; b2.vy += c.ny * p2; b2.vz += c.nz * p2;
            const float a2 = applied * c.invI2;
            b2.wx += c.r2xNx * a2; b2.wy += c.r2xNy * a2; b2.wz += c.r2xNz * a2;
        }
    }
    double sum = 0.0;
    for (const ContactIso &c : contacts) sum += c.lambdaN;
    return sum;
}

static double batch_convex_support(const std::vector<Vec3> &verts, uint32_t numHulls, uint32_t vertsPerHull, const std::vector<Vec3> &dirs) {
    double acc = 0.0;
    for (uint32_t h = 0; h < numHulls; ++h) {
        const Vec3 *base = verts.data() + size_t(h) * vertsPerHull;
        for (size_t d = 0; d < dirs.size(); ++d) {
            const Vec3 &dir = dirs[d];
            float best = -1e30f;
            uint32_t bestIdx = 0;
            for (uint32_t v = 0; v < vertsPerHull; ++v) {
                const float dot = base[v].x * dir.x + base[v].y * dir.y + base[v].z * dir.z;
                if (dot > best) {
                    best = dot;
                    bestIdx = v;
                }
            }
            acc += double(best) + double(bestIdx) * 1e-4;
        }
    }
    return acc;
}

int main() {
    uint32_t rng = 0x13572468u;

    // 1. 4,650 boxes matching #34 (10 pyramids of height 30)
    std::vector<Aabb> boxes;
    boxes.reserve(4650);
    for (int p = 0; p < 10; ++p) {
        const float pz = float(p) * 3.0f;
        for (int row = 0; row < 30; ++row) {
            const int count = 30 - row;
            for (int col = 0; col < count; ++col) {
                const float cx = (float(col) - 0.5f * float(count)) * 1.05f;
                const float cy = 0.5f + float(row) * 1.01f;
                boxes.push_back({ cx - 0.52f, cy - 0.52f, pz - 0.52f, cx + 0.52f, cy + 0.52f, pz + 0.52f });
            }
        }
    }

    // 2. 8,192 isotropic contacts across 4,650 bodies
    std::vector<SolverBody> bodies(4650);
    for (auto &b : bodies) {
        b.vx = (rand01(rng) - 0.5f) * 0.2f;
        b.vy = (rand01(rng) - 0.5f) * 0.2f;
        b.vz = (rand01(rng) - 0.5f) * 0.2f;
        b.wx = (rand01(rng) - 0.5f) * 0.1f;
        b.wy = (rand01(rng) - 0.5f) * 0.1f;
        b.wz = (rand01(rng) - 0.5f) * 0.1f;
        b.pad0 = b.pad1 = 0.0f;
    }
    std::vector<ContactIso> contacts(8192);
    for (size_t i = 0; i < contacts.size(); ++i) {
        ContactIso &c = contacts[i];
        c.b1 = uint32_t(i % 4649);
        c.b2 = uint32_t((i * 17 + 1) % 4650);
        if (c.b1 == c.b2) c.b2 = (c.b2 + 1) % 4650;
        c.effMassN = 0.5f + rand01(rng) * 0.5f;
        c.biasN = rand01(rng) * 0.05f;
        c.lambdaN = rand01(rng) * 0.1f;
        c.nx = 0.0f; c.ny = 1.0f; c.nz = 0.0f;
        c.r1xNx = (rand01(rng) - 0.5f) * 0.4f;
        c.r1xNy = (rand01(rng) - 0.5f) * 0.4f;
        c.r1xNz = (rand01(rng) - 0.5f) * 0.4f;
        c.r2xNx = (rand01(rng) - 0.5f) * 0.4f;
        c.r2xNy = (rand01(rng) - 0.5f) * 0.4f;
        c.r2xNz = (rand01(rng) - 0.5f) * 0.4f;
        c.invM1 = 1.0f; c.invM2 = 1.0f; c.invI1 = 1.5f; c.invI2 = 1.5f;
    }

    // 3. 1,024 hulls x 64 verts x 64 directions
    const uint32_t numHulls = 1024;
    const uint32_t vertsPerHull = 64;
    std::vector<Vec3> verts(size_t(numHulls) * vertsPerHull);
    for (auto &v : verts) {
        v.x = rand01(rng) * 2.0f - 1.0f;
        v.y = rand01(rng) * 2.0f - 1.0f;
        v.z = rand01(rng) * 2.0f - 1.0f;
    }
    std::vector<Vec3> dirs(64);
    for (auto &d : dirs) {
        float x = rand01(rng) * 2.0f - 1.0f;
        float y = rand01(rng) * 2.0f - 1.0f;
        float z = rand01(rng) * 2.0f - 1.0f;
        float inv = 1.0f / std::sqrt(x * x + y * y + z * z + 1e-12f);
        d = { x * inv, y * inv, z * inv };
    }

    uint64_t ov = 0;
    for (int rep = 0; rep < 6; ++rep) ov ^= find_aabb_overlaps(boxes);
    const double sol = solve_contact_iso(contacts, bodies, 10);
    double sup = 0.0;
    for (int rep = 0; rep < 4; ++rep) sup += batch_convex_support(verts, numHulls, vertsPerHull, dirs);

    std::printf("ov=0x%016llx sol=%.4f sup=%.4f\n", static_cast<unsigned long long>(ov), sol, sup);
    return 0;
}
