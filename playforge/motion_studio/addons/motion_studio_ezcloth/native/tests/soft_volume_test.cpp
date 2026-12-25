#include "../solver.hpp"
#include <cstdio>
#include <cstdlib>
#include <limits>

using namespace ez;

static void check(bool ok, const char *message) {
    if (!ok) {
        std::fprintf(stderr, "FAILED: %s\n", message);
        std::exit(1);
    }
}

static bool near(float x, float y) { return std::abs(x-y) < 1.e-5f; }

int main() {
    SoftVolume volume;
    std::vector<Vec> tetra{{0,0,0},{1,0,0},{0,1,0},{0,0,1}};
    // One deliberately reversed face.
    std::vector<int32_t> closed{0,1,2, 0,1,3, 0,3,2, 1,2,3};
    check(volume.build(tetra, closed, 0, false), "closed surface without back");
    auto x = tetra;
    x[3].z = .8f;
    volume.solve(x, {}, {0,0,0,1}, .5f);
    check(near(volume.max_error(),.2f) && near(x[3].z,.9f), "signed volume and stiffness");
    volume.solve(x, {}, {0,0,0,1}, 1);
    check(near(x[3].z,1) && near(x[0].z,0), "restore closed volume with pinned base");
    x[3].z = .9f;
    volume.solve(x, {}, {0,1,2,0}, 1);
    check(x[1].x > 1 && near(x[2].y-1, 2*(x[1].x-1)), "inverse mass ratio");

    std::vector<Vec> plane{{0,0,0},{1,0,0},{1,1,0},{0,1,0}};
    std::vector<int32_t> open{0,1,2, 0,3,2};
    check(!volume.build(plane, open, .25f, false), "reject missing back");
    check(volume.build(plane, open, .25f), "flat open patch with inconsistent winding");
    auto target = plane;
    for (auto &v : target) v = {10,20+v.x,30+v.y};
    x = target;
    std::vector<float> w{0,0,1,0};
    volume.solve(x, target, w, 1);
    check(near(volume.max_error(),0), "back rotates and translates with target");
    x[2].x -= .15f;
    volume.solve(x, target, w, 1);
    check(near(volume.max_error(),.2f) && x[2].x > 9.85f, "open volume restoration");
    for (int j = 0; j < 5; ++j) volume.solve(x, target, w, 1);
    check(volume.max_error() < 1.e-5f && near(x[0].x,10), "open convergence and pin");
    auto mixed = tetra;
    mixed.insert(mixed.end(),plane.begin(),plane.end());
    closed.insert(closed.end(),{4,5,6,4,6,7});
    check(volume.build(mixed,closed,.25f) && volume.count()==2, "independent patches");
    std::vector<int> owners(mixed.size(), -1);
    check(volume.claim_region(0,owners) && volume.claim_region(1,owners) &&
          !volume.claim_region(0,owners) && !volume.claim_region(2,owners), "independent region pairs");
    auto output=mixed;
    Vec shift=volume.separate(output.data(),0,1,Vec{0,3,0},.2f);
    check(near(shift.y,.6f) && near(output[0].y-output[6].y,.2f), "normalised separation axis");
    check(near(output[2].y-output[0].y,1) && near(output[6].y-output[4].y,1), "rigid output");
    check(near(volume.separate(output.data(),0,1,Vec{0,1,0},.1f).y,0), "no attraction");
    check(near(volume.separate(output.data(),0,1,Vec{},1).y,0), "coincident anchors");
    x = mixed;
    x[3].z = .9f;
    for (int i = 4; i < 8; ++i) x[i].z = .025f;
    volume.solve(x, mixed, std::vector<float>(8,1), 1);
    check(x[3].z > .9f && x[6].z < .025f, "opposite volume errors do not cancel");
    check(volume.build(mixed,closed,.25f,false) && volume.count()==1, "closed-only filter");
    check(!volume.build(plane,{0,1,4},1) && volume.count()==0, "bad index clears cached state");
    check(!volume.build(plane,{0,1,1},1), "degenerate face");
    check(!volume.build(plane,{0,1,2,0,1,3,1,0,2},1), "non-manifold edge");
    check(volume.build(plane,open,.25f), "rebuild");
    x = plane;
    x[2].z = -1;
    volume.solve(x, plane, {0,0,0,0}, 1);
    volume.solve(x, plane, w, std::numeric_limits<float>::quiet_NaN());
    volume.solve(x, {}, w, 1);
    check(near(x[2].z,-1), "pinned, NaN stiffness, and missing target");
    volume.solve(x, plane, w, 1);
    Vec d = x[2]-Vec{1,1,-1};
    check(dot(d,d) > 0 && dot(d,d) < .09f, "bounded correction under inversion");
    std::puts("soft volume tests passed");
}
