#include "../free_sheet.hpp"
#include <cstdio>
#include <cstdlib>

static void check(bool value, const char *what) {
    if (!value) {
        std::fprintf(stderr, "FAILED: %s\n", what);
        std::exit(1);
    }
}

int main() {
    std::vector<ez::Vec> vertices;
    std::vector<float> mass;
    std::vector<int32_t> indices;
    constexpr int n = 32;
    for (int u=0; u<n; ++u) for (int v=0; v<n; ++v) {
        vertices.push_back({u*(10.f/31)*100, -v*(10.f/31)*100, 0});
        mass.push_back(v ? 1.f/15 : 0.f);
        if (u+1<n && v+1<n) {
            const int a = u*n+v;
            indices.insert(indices.end(), {a,a+1,a+n+1,a,a+n+1,a+n});
        }
    }
    ez::FreeSheet cloth;
    const int count = static_cast<int>(indices.size());
    check(!cloth.configure(vertices, mass, indices.data(), count-1), "truncated triangle");
    check(!cloth.configure(vertices, std::vector<float>(n*n,1), indices.data(), count), "no pins");
    for (int width : {1,4,8}) {
        check(cloth.configure(vertices, mass, indices.data(), count), "sheet setup");
        float low = 0, max_ratio = 0;
        for (int frame=0; frame<660; ++frame) {
            cloth.step(1.f/60, {0,0,-980}, width);
            const auto &p = cloth.positions();
            if (frame==0) check(std::abs(p.back().z + 980.f/3600) < .001f, "gravity cm/s^2");
            for (int i=0; i<n*n; ++i) {
                check(std::isfinite(ez::dot(p[i],p[i])), "finite position");
                if (i%n==0) check(ez::length(p[i]-vertices[i])==0, "fixed pin");
                low = std::min(low, p[i].z);
            }
            for (int i=0; i<count; ++i) {
                int a=indices[i], b=indices[i%3==2 ? i-2 : i+1];
                max_ratio = std::max(max_ratio, ez::length(p[a]-p[b])/ez::length(vertices[a]-vertices[b]));
            }
        }
        check(low >= -1000.1f && low < -990.f, "free fall limited by the anchor");
        check(max_ratio < 1.15f, "peak edge extension");
        std::printf("PASS sheet width=%d low_cm=%.3f peak_ratio=%.4f\n", width, low, max_ratio);
    }
}
