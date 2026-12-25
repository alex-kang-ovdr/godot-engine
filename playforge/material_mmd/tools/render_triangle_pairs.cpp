#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <limits>
#include <numeric>
#include <vector>

#if defined(_WIN32)
#define RT_EXPORT extern "C" __declspec(dllexport)
#else
#define RT_EXPORT extern "C" __attribute__((visibility("default")))
#endif

namespace {
using V = std::array<double, 3>;
struct Tri {
  int id;
  int v[3];
  V p[3];
  V lo, hi, center;
};
struct Node {
  V lo, hi;
  int begin, end;
  int left = -1, right = -1;
  bool leaf() const { return left < 0; }
};
struct Hit {
  int a, b;
  float measure;
};

V add(V a, V b) { return {a[0] + b[0], a[1] + b[1], a[2] + b[2]}; }
V sub(V a, V b) { return {a[0] - b[0], a[1] - b[1], a[2] - b[2]}; }
V mul(V a, double s) { return {a[0] * s, a[1] * s, a[2] * s}; }
double dot(V a, V b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }
V cross(V a, V b) {
  return {a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2],
          a[0] * b[1] - a[1] * b[0]};
}
double norm(V a) { return std::sqrt(dot(a, a)); }
V readv(const float *p, int i) {
  return {double(p[i * 3]), double(p[i * 3 + 1]), double(p[i * 3 + 2])};
}

bool overlap(const V &al, const V &ah, const V &bl, const V &bh, double e) {
  for (int k = 0; k < 3; k++)
    if (ah[k] < bl[k] - e || bh[k] < al[k] - e)
      return false;
  return true;
}
int build(std::vector<Node> &ns, std::vector<int> &order,
          const std::vector<Tri> &ts, int begin, int end) {
  Node n;
  n.begin = begin;
  n.end = end;
  n.lo = {INFINITY, INFINITY, INFINITY};
  n.hi = {-INFINITY, -INFINITY, -INFINITY};
  V clo = n.lo, chi = n.hi;
  for (int i = begin; i < end; i++) {
    const Tri &t = ts[order[i]];
    for (int k = 0; k < 3; k++) {
      n.lo[k] = std::min(n.lo[k], t.lo[k]);
      n.hi[k] = std::max(n.hi[k], t.hi[k]);
      clo[k] = std::min(clo[k], t.center[k]);
      chi[k] = std::max(chi[k], t.center[k]);
    }
  }
  int at = (int)ns.size();
  ns.push_back(n);
  if (end - begin <= 8)
    return at;
  int axis = 0;
  for (int k = 1; k < 3; k++)
    if (chi[k] - clo[k] > chi[axis] - clo[axis])
      axis = k;
  int mid = (begin + end) / 2;
  std::nth_element(
      order.begin() + begin, order.begin() + mid, order.begin() + end,
      [&](int a, int b) { return ts[a].center[axis] < ts[b].center[axis]; });
  int l = build(ns, order, ts, begin, mid), r = build(ns, order, ts, mid, end);
  ns[at].left = l;
  ns[at].right = r;
  return at;
}

bool point_inside(const V &p, const Tri &t, double e, bool strict) {
  V v0 = sub(t.p[1], t.p[0]), v1 = sub(t.p[2], t.p[0]), v2 = sub(p, t.p[0]);
  double d00 = dot(v0, v0), d01 = dot(v0, v1), d11 = dot(v1, v1),
         d20 = dot(v2, v0), d21 = dot(v2, v1);
  double den = d00 * d11 - d01 * d01;
  if (std::abs(den) <= e * e)
    return false;
  double u = (d11 * d20 - d01 * d21) / den, v = (d00 * d21 - d01 * d20) / den,
         w = 1 - u - v;
  return strict ? (u > e && v > e && w > e) : (u >= -e && v >= -e && w >= -e);
}

void add_unique(std::vector<V> &out, V p, double e) {
  for (V q : out)
    if (norm(sub(p, q)) <= e * 4)
      return;
  out.push_back(p);
}
void edge_plane_points(const Tri &src, const Tri &plane, const V &pn, double pe,
                       double e, std::vector<V> &out) {
  double d[3];
  for (int i = 0; i < 3; i++)
    d[i] = dot(pn, sub(src.p[i], plane.p[0]));
  for (int i = 0; i < 3; i++) {
    int j = (i + 1) % 3;
    double a = d[i], b = d[j];
    if (std::abs(a) <= pe && point_inside(src.p[i], plane, e, false))
      add_unique(out, src.p[i], e);
    if ((a < -pe && b > pe) || (a > pe && b < -pe)) {
      double t = a / (a - b);
      V p = add(src.p[i], mul(sub(src.p[j], src.p[i]), t));
      if (point_inside(p, plane, e, false))
        add_unique(out, p, e);
    }
  }
}

double coplanar_area(const Tri &a, const Tri &b, const V &n, double e) {
  int drop = 0;
  if (std::abs(n[1]) > std::abs(n[drop]))
    drop = 1;
  if (std::abs(n[2]) > std::abs(n[drop]))
    drop = 2;
  auto proj = [&](V p) {
    return drop == 0   ? std::array<double, 2>{p[1], p[2]}
           : drop == 1 ? std::array<double, 2>{p[0], p[2]}
                       : std::array<double, 2>{p[0], p[1]};
  };
  using P = std::array<double, 2>;
  std::vector<P> poly{proj(a.p[0]), proj(a.p[1]), proj(a.p[2])};
  P q[3] = {proj(b.p[0]), proj(b.p[1]), proj(b.p[2])};
  double orient = (q[1][0] - q[0][0]) * (q[2][1] - q[0][1]) -
                  (q[1][1] - q[0][1]) * (q[2][0] - q[0][0]);
  double sign = orient >= 0 ? 1 : -1;
  for (int edge = 0; edge < 3 && !poly.empty(); edge++) {
    P x = q[edge], y = q[(edge + 1) % 3];
    auto side = [&](P p) {
      return sign *
             ((y[0] - x[0]) * (p[1] - x[1]) - (y[1] - x[1]) * (p[0] - x[0]));
    };
    std::vector<P> next;
    P prev = poly.back();
    double dp = side(prev);
    for (P cur : poly) {
      double dc = side(cur);
      bool ip = dp >= -e, ic = dc >= -e;
      if (ip != ic) {
        double den = dp - dc;
        if (std::abs(den) > 1e-30) {
          double t = dp / den;
          next.push_back({prev[0] + (cur[0] - prev[0]) * t,
                          prev[1] + (cur[1] - prev[1]) * t});
        }
      }
      if (ic)
        next.push_back(cur);
      prev = cur;
      dp = dc;
    }
    poly.swap(next);
  }
  if (poly.size() < 3)
    return 0;
  double area = 0;
  for (size_t i = 0; i < poly.size(); i++) {
    P p = poly[i], r = poly[(i + 1) % poly.size()];
    area += p[0] * r[1] - p[1] * r[0];
  }
  return std::abs(area) * 0.5;
}

bool intersect(const Tri &a, const Tri &b, double e, float &result) {
  V na = cross(sub(a.p[1], a.p[0]), sub(a.p[2], a.p[0]));
  V nb = cross(sub(b.p[1], b.p[0]), sub(b.p[2], b.p[0]));
  double la = norm(na), lb = norm(nb);
  if (la <= e * e || lb <= e * e)
    return false;
  na = mul(na, 1 / la);
  nb = mul(nb, 1 / lb);
  double da[3], db[3];
  for (int i = 0; i < 3; i++) {
    da[i] = dot(na, sub(b.p[i], a.p[0]));
    db[i] = dot(nb, sub(a.p[i], b.p[0]));
  }
  auto one_side = [e](const double d[3]) {
    return (d[0] > e && d[1] > e && d[2] > e) ||
           (d[0] < -e && d[1] < -e && d[2] < -e);
  };
  if (one_side(da) || one_side(db))
    return false;
  double parallel = norm(cross(na, nb));
  double plane = std::abs(dot(na, sub(b.p[0], a.p[0])));
  if (parallel <= 1e-9 && plane <= e) {
    double area = coplanar_area(a, b, na, e);
    if (area > e * e) {
      result = float(-std::sqrt(area));
      return true;
    }
    return false;
  }
  if (parallel <= 1e-12)
    return false;
  std::vector<V> pts;
  pts.reserve(6);
  edge_plane_points(a, b, nb, e, e, pts);
  edge_plane_points(b, a, na, e, e, pts);
  if (pts.size() < 2)
    return false;
  V dir = cross(na, nb);
  double dl = norm(dir);
  if (dl <= 1e-15)
    return false;
  dir = mul(dir, 1 / dl);
  auto mm = std::minmax_element(pts.begin(), pts.end(), [&](V x, V y) {
    return dot(x, dir) < dot(y, dir);
  });
  V lo = *mm.first, hi = *mm.second;
  double len = norm(sub(hi, lo));
  if (len <= e * 4)
    return false;
  V mid = mul(add(lo, hi), .5);
  if (!point_inside(mid, a, e, true) || !point_inside(mid, b, e, true))
    return false;
  result = float(len);
  return true;
}

struct Search {
  const std::vector<Node> &nodes;
  const std::vector<int> &order;
  const std::vector<Tri> &tris;
  double eps;
  std::vector<Hit> &hits;
  int capacity;
  int total = 0;
  void leaf_pair(const Node &x, const Node &y, bool same) {
    if (same) {
      for (int i = x.begin; i < x.end; i++)
        for (int j = i + 1; j < x.end; j++)
          test(order[i], order[j]);
    } else
      for (int i = x.begin; i < x.end; i++)
        for (int j = y.begin; j < y.end; j++)
          test(order[i], order[j]);
  }
  void test(int ia, int ib) {
    const Tri &a = tris[ia];
    const Tri &b = tris[ib];
    if (!overlap(a.lo, a.hi, b.lo, b.hi, eps))
      return;
    for (int i = 0; i < 3; i++)
      for (int j = 0; j < 3; j++)
        if (a.v[i] == b.v[j])
          return;
    float value;
    if (intersect(a, b, eps, value)) {
      total++;
      if ((int)hits.size() < capacity)
        hits.push_back({std::min(a.id, b.id), std::max(a.id, b.id), value});
    }
  }
  void cross_nodes(int ia, int ib) {
    const Node &a = nodes[ia];
    const Node &b = nodes[ib];
    if (!overlap(a.lo, a.hi, b.lo, b.hi, eps))
      return;
    if (a.leaf() && b.leaf()) {
      leaf_pair(a, b, false);
      return;
    }
    if (b.leaf() || (!a.leaf() && (a.end - a.begin) >= (b.end - b.begin))) {
      cross_nodes(a.left, ib);
      cross_nodes(a.right, ib);
    } else {
      cross_nodes(ia, b.left);
      cross_nodes(ia, b.right);
    }
  }
  void self(int i) {
    const Node &n = nodes[i];
    if (n.leaf()) {
      leaf_pair(n, n, true);
      return;
    }
    self(n.left);
    self(n.right);
    cross_nodes(n.left, n.right);
  }
};
} // namespace

// Input vertices and output lengths use model-space metres. Each output pair
// contains ascending input triangle indices. Coplanar area overlap is encoded
// as a negative sqrt(area) in metres. The return value is the full number of
// intersections, even when capacity truncates the output arrays.
// Build the optimized Windows DLL with:
// clang++ -std=c++17 -O2 -DNDEBUG -shared tools/render_triangle_pairs.cpp -o
// render_fast.dll
RT_EXPORT int intersections(int nv, const float *xyz, int nt,
                            const int *triangles, int *pair_ids, float *lengths,
                            int capacity) {
  if (nv < 0 || nt < 0 || !xyz || !triangles || capacity < 0)
    return -1;
  std::vector<Tri> ts;
  ts.reserve(nt);
  V world_lo{INFINITY, INFINITY, INFINITY},
      world_hi{-INFINITY, -INFINITY, -INFINITY};
  for (int i = 0; i < nt; i++) {
    Tri t{};
    t.id = i;
    bool valid = true;
    for (int j = 0; j < 3; j++) {
      int v = triangles[i * 3 + j];
      if (v < 0 || v >= nv) {
        valid = false;
        break;
      }
      t.v[j] = v;
      t.p[j] = readv(xyz, v);
    }
    if (!valid)
      continue;
    t.lo = {INFINITY, INFINITY, INFINITY};
    t.hi = {-INFINITY, -INFINITY, -INFINITY};
    for (int k = 0; k < 3; k++) {
      if (!std::isfinite(t.p[k][0]) || !std::isfinite(t.p[k][1]) ||
          !std::isfinite(t.p[k][2])) {
        valid = false;
        break;
      }
      for (int d = 0; d < 3; d++) {
        t.lo[d] = std::min(t.lo[d], t.p[k][d]);
        t.hi[d] = std::max(t.hi[d], t.p[k][d]);
      }
    }
    if (!valid)
      continue;
    t.center = mul(add(add(t.p[0], t.p[1]), t.p[2]), 1.0 / 3.0);
    for (int d = 0; d < 3; d++) {
      world_lo[d] = std::min(world_lo[d], t.lo[d]);
      world_hi[d] = std::max(world_hi[d], t.hi[d]);
    }
    ts.push_back(t);
  }
  if (ts.empty())
    return 0;
  double scale = std::max(1.0, norm(sub(world_hi, world_lo)));
  double eps = scale * 1e-8;
  std::vector<int> order(ts.size());
  std::iota(order.begin(), order.end(), 0);
  std::vector<Node> nodes;
  nodes.reserve(ts.size() * 2);
  int root = build(nodes, order, ts, 0, (int)ts.size());
  std::vector<Hit> hits;
  hits.reserve(std::min((size_t)capacity, ts.size() * 2));
  Search search{nodes, order, ts, eps, hits, capacity};
  search.self(root);
  int written = (int)hits.size();
  if (pair_ids && lengths)
    for (int i = 0; i < written; i++) {
      pair_ids[i * 2] = hits[i].a;
      pair_ids[i * 2 + 1] = hits[i].b;
      lengths[i] = hits[i].measure;
    }
  return search.total;
}
