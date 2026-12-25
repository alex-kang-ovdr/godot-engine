#include "../hull_contact.hpp"
#include <cassert>
#include <cmath>
#include <vector>

using namespace ez::hull;
static bool near(float a, float b, float eps=1e-4f) { return std::fabs(a-b) < eps; }

int main() {
    const std::vector<Vec3> cube = {
        {-1,-1,-1},{1,-1,-1},{-1,1,-1},{1,1,-1},
        {-1,-1,1},{1,-1,1},{-1,1,1},{1,1,1}
    };
    for (Kind kind : {Kind::Kd16, Kind::Kd32, Kind::Kd64}) {
        Hull h;
        assert(h.build(cube, kind));
        assert(h.planes.size() == std::size_t(int(kind)));
        assert(near(h.bounds.min.x,-1) && near(h.bounds.max.z,1));
        assert(near(h.center.x,0) && near(h.radius,std::sqrt(3.f)));

        Stats stats;
        Vec3 p{1.25f,0,0};
        assert(project_sphere(p, {0.8f,0,0}, 0.5f, h, 0.f, &stats));
        assert(near(p.x,1.5f));
        assert(stats.hull_tests == 1 && stats.contacts == 1);
        assert(near(stats.total_depth,0.25f) && near(stats.max_depth,0.25f));

        // A center that crossed into the solid exits on its previous side.
        p = {0.9f,0,0};
        assert(project_sphere(p, {1.2f,0,0}, 0.1f, h));
        assert(near(p.x,1.1f));

        // Friction removes tangential frame motion while keeping normal clearance.
        p = {1.1f,0.5f,0};
        assert(project_sphere(p, {1.1f,0,0}, 0.2f, h, 0.5f));
        assert(near(p.x,1.2f) && near(p.y,0.25f));

        p = {3,0,0};
        assert(!project_sphere(p, {3,0,0}, 0.2f, h));
        assert(near(p.x,3));
    }
    Hull invalid;
    assert(!invalid.build({}, Kind::Kd16));
}
