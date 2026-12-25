#include "../contact_candidates.hpp"
#include <cstdio>
#include <cstdlib>
#include <random>

using namespace ez;

// Compare every ordered candidate list before and after simulated contacts.
// Non-contiguous movable IDs exercise pins and all four scalar tail lengths.
static void exercise(ContactCandidates &cache, int count) {
    std::mt19937 random(173 + count);
    auto value = [&]() { return (int(random() % 2049) - 1024) / 512.f; };
    std::vector<Vec> x(2*count);
    std::vector<int> ids;
    for (int i = 0; i < count; ++i) {
        ids.push_back(2*i+1);
        x[ids.back()] = {value(), value(), value()};
    }
    constexpr float radius = .125f, band = radius / 64;
    std::vector<Capsule> shapes = {
        {{10,0,0}, {10,0,0}, .5f, .5f, {}},
        {{11,0,0}, {11,1,0}, .2f, .4f, {}}
    };
    x[ids.front()] = x[ids.back()] = {10,0,0};
    for (int i = 0; i < 128; ++i) {
        Vec a{value(),value(),value()}, b{value(),value(),value()};
        shapes.push_back({a,b,.3f,i%2 ? .3f : .6f,{}});
    }
    auto reference = x;
    auto correct = [](std::vector<Vec> &p, int i, int j) {
        if (!j) p[i].x = 11.f;
        else p[i].y += .125f;
    };
    std::vector<std::vector<int>> expected(shapes.size());
    for (int j = 0; j < int(shapes.size()); ++j) {
        const auto &s = shapes[j];
        btCloth::FContactBounds box(s.a,s.b,std::max(s.ra,s.rb)+band);
        for (int i : ids) if (!box.Reject(reference[i],radius)) {
            expected[j].push_back(i);
            correct(reference,i,j);
        }
    }
    if (expected[1].size() != 2) std::abort();
    cache.visit(ids,x,radius,shapes,band,[&](int j,const std::vector<int> &hits) {
        if (hits.empty() || hits != expected[j]) std::abort();
        for (int i : hits) correct(x,i,j);
        expected[j].clear();
    });
    for (const auto &hits : expected) if (!hits.empty()) std::abort();
}

int main() {
    ContactCandidates cache;
    for (int n : {32,33,34,35,363,56,193,111,115,3}) exercise(cache,n);
    std::puts("PASS contact candidates: ordered bounds, pins, tails and contact handoff");
}
