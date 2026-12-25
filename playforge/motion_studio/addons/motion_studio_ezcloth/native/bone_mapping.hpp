#pragma once
#include <algorithm>
#include <vector>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/variant.hpp>

namespace godot {
// A map owns immutable bind data for a section. Simulation, contact correction
// and Skeleton3D writes stay with the caller. All coordinates are model local.
class EzClothBoneMap : public RefCounted {
    GDCLASS(EzClothBoneMap, RefCounted)
    using Points = PackedVector3Array;
    using Ids = PackedInt32Array;
    struct Segment {
        Vector2i head, tail;
        int side, support;
        Transform3D rest;
        Basis frame, relative;
        Vector3 offset;
    };
    std::vector<std::vector<Segment>> chains;
    bool grid = false;
    Vector3 center;
    float follow = 0;

    static Basis limited(Basis cur, Basis expected, float degrees) {
        Quaternion q = (expected.transposed() * cur).orthonormalized().get_rotation_quaternion();
        if (q.w < 0) q = -q;
        float angle = q.get_angle(), max_angle = Math::deg_to_rad(degrees);
        if (angle > max_angle && angle > .0001f) {
            Vector3 axis = q.get_axis();
            if (axis.is_finite() && axis.length_squared() > .5f)
                return (expected * Basis(Quaternion(axis.normalized(), max_angle))).orthonormalized();
        }
        return cur;
    }
    static Vector3 midpoint(const Points &p, Vector2i r, Vector3 fallback) {
        if (r.x < 0) return fallback;
        return r.y < 0 ? p[r.x] : (p[r.x] + p[r.y]) * .5f;
    }
public:
    // Barycentric anchors on an animated triangle, with a capped rotation delta.
    static Basis triangle_basis(Vector3 a, Vector3 b, Vector3 c) {
        Vector3 x = b-a;
        if (x.length_squared()<1e-10) return {};
        x.normalize();
        Vector3 z=x.cross(c-a);
        if (z.length_squared()<1e-10) return {};
        z.normalize();
        return Basis(x,z.cross(x),z);
    }
    Transform3D triangle_pose(const Points &p,const Points &targets,const Ids &triangle,
                              Vector3 bary,Quaternion animated,float limit_rad) const {
        if (triangle.size()!=3) return {};
        int a=triangle[0], b=triangle[1], c=triangle[2];
        if (std::min({a,b,c})<0 || std::max({a,b,c})>=std::min(p.size(),targets.size())) return {};
        Basis from=triangle_basis(targets[a],targets[b],targets[c]);
        Basis to=triangle_basis(p[a],p[b],p[c]);
        Quaternion delta=(to*from.transposed()).get_rotation_quaternion().normalized();
        float angle=Quaternion().angle_to(delta);
        if (angle>limit_rad && angle>1e-5) delta=Quaternion().slerp(delta,limit_rad/angle);
        return Transform3D(Basis((delta*animated).normalized()),p[a]*bary.x+p[b]*bary.y+p[c]*bary.z);
    }
    Basis segment_frame(Vector3 head, Vector3 tail, Vector3 side, Vector3 origin) const {
        Vector3 y = tail - head;
        y = y.length_squared() < 1e-8 ? Vector3(0,-1,0) : y.normalized();
        Vector3 ref(1,0,0);
        if (side.is_finite() && side.distance_squared_to(head) > 1e-7)
            ref = (side - head).normalized();
        else {
            Vector3 out = head - origin;
            out.y = 0;
            if (out.length_squared() > 1e-6) {
                ref = out.normalized().cross(y);
                if (ref.length_squared() > 1e-6) ref.normalize();
            }
        }
        Vector3 z = ref.cross(y);
        if (z.length_squared() < 1e-7)
            z = (Math::abs(y.z) < .85 ? Vector3(0,0,1) : Vector3(1,0,0)).cross(y);
        z.normalize();
        return Basis(y.cross(z).normalized(), y, z);
    }
    bool configure_segments(Array input, bool shared, Vector3 origin, float weight) {
        chains.clear();
        grid = shared;
        center = origin;
        follow = weight;
        for (int i=0; i<input.size(); ++i) {
            Dictionary chain = input[i];
            Array bones = chain["bones"];
            if (bones.is_empty()) return false;
            auto &list = chains.emplace_back();
            for (int j=0; j<bones.size(); ++j) {
                Dictionary b = bones[j];
                Segment s{b["head_row"], b["tail_row"], int(b["side_v"]), int(b.get("support",-1)),
                    b["rest_g"], b["rest_frame"], b.get("rest_rel_rot",Basis()), b["rest_head_offset"]};
                if (grid && std::min({s.head.x,s.head.y,s.tail.x,s.tail.y}) < 0) return false;
                list.push_back(s);
            }
        }
        return !chains.empty();
    }
    Array segment_poses(const Points &p, const Points &offsets, Transform3D anchor, Array roots, float limit) const {
        Array output;
        if (roots.size() != int(chains.size())) return output;
        int i = 0;
        for (const auto &chain : chains) {
            Transform3D parent = roots[i++];
            Basis prev;
            for (const auto &s : chain) {
                if (std::max({s.head.x,s.head.y,s.tail.x,s.tail.y,s.side}) >= p.size()) return {};
                Vector3 head = midpoint(p,s.head,s.rest.origin);
                Vector3 tail = midpoint(p,s.tail,head+Vector3(0,-.05f,0));
                Vector3 side = s.side < 0 ? head : p[s.side];
                if (grid) side = head + ((p[s.head.y]-p[s.head.x])+(p[s.tail.y]-p[s.tail.x]))*.25f;
                Basis cur = segment_frame(head,tail,side,center);
                if (&s != &chain.front() && limit < 179) cur = limited(cur,prev*s.relative,limit);
                prev = cur;
                Transform3D pose;
                if (offsets.is_empty()) {
                    Basis delta = (cur*s.frame.transposed()).orthonormalized();
                    pose = Transform3D((delta*s.rest.basis).orthonormalized(),head+delta.xform(s.offset));
                } else {
                    if (s.support < 0 || s.support >= offsets.size()) return {};
                    Vector3 axis = anchor.basis.xform(s.frame.get_column(1));
                    Basis swing(Quaternion(axis.normalized(),cur.get_column(1).normalized()));
                    Basis rotation = Basis().slerp(swing,follow)*anchor.basis;
                    pose = Transform3D(rotation*s.rest.basis,anchor.xform(s.rest.origin)+offsets[s.support]);
                }
                output.append(parent.affine_inverse()*pose);
                parent = pose;
            }
        }
        return output;
    }

private:
    struct Patch {
        Ids ids, triangles;
        PackedFloat32Array heights;
        PackedVector2Array gradients;
        Transform3D inverse;
        Basis fallback;
        Vector3 rest;
        int last = -1;

        bool load(Dictionary d, Basis basis) {
            ids = d["ids"];
            triangles = d.get("triangles",Ids());
            heights = d.get("heights",PackedFloat32Array());
            gradients = d.get("gradients",PackedVector2Array());
            inverse = d.get("inverse",Transform3D());
            rest = d.get("pivot",inverse.affine_inverse().origin);
            fallback = basis;
            if (d.has("normal")) fallback.set_column(2,d["normal"]);
            if (ids.is_empty() || triangles.size()%3 ||
                    (gradients.is_empty() ? heights.size() : gradients.size()) != ids.size()) return false;
            for (auto a : {ids,triangles}) {
                for (int i=0; i<a.size(); ++i) {
                    if (a[i]<0) return false;
                    last = std::max(last,a[i]);
                }
            }
            return true;
        }
        Transform3D frame(const Points &p) const {
            Vector3 origin, dx, dy;
            for (int i=0; i<ids.size(); ++i) {
                Vector3 v = p[ids[i]];
                origin += v;
                if (!gradients.is_empty()) {
                    dx += v * gradients[i].x;
                    dy += v * gradients[i].y;
                }
            }
            origin /= ids.size();
            if (!gradients.is_empty()) {
                Vector3 n = dx.cross(dy);
                if (n.length_squared() <= 1e-8 || dx.length_squared() <= 1e-8)
                    return Transform3D(fallback,origin);
                Vector3 x = dx.normalized(), z = n.normalized();
                return Transform3D(Basis(x,z.cross(x),z),origin);
            }
            Vector3 n = normal(p,triangles);
            n = n.length_squared() < 1e-12 ? fallback.get_column(2) : n.normalized();
            for (int i=0; i<ids.size(); ++i) dy += (p[ids[i]]-origin)*heights[i];
            dy = dy.slide(n);
            if (dy.length_squared()<1e-8)
                dy = (Math::abs(n.x)<.9 ? Vector3(1,0,0) : Vector3(0,1,0)).slide(n);
            dy.normalize();
            Vector3 x = dy.cross(n).normalized();
            return Transform3D(Basis(x,dy,x.cross(dy).normalized()),origin);
        }
    };
    static Vector3 normal(const Points &p, const Ids &t) {
        Vector3 n;
        for (int i=0; i+2<t.size(); i+=3) {
            int a=t[i], b=t[i+1], c=t[i+2];
            if (std::min({a,b,c})>=0 && std::max({a,b,c})<p.size())
                n += (p[b]-p[a]).cross(p[c]-p[a]);
        }
        return n;
    }
    std::vector<Patch> patches;
    bool twist = false;
public:
    Vector3 patch_normal(const Points &p,const Ids &t) const { return normal(p,t); }
    Transform3D patch_frame(Dictionary data, const Points &p, Basis fallback) const {
        Patch patch;
        if (!patch.load(data,fallback) || patch.last>=p.size()) return Transform3D();
        return patch.frame(p);
    }
    bool configure_patches(Array data, bool smooth) {
        patches.clear();
        twist = smooth;
        if (smooth && data.size()<36) return false;
        for (int i=0; i<data.size(); ++i) {
            Dictionary d = data[i];
            Transform3D inv = d["inverse"];
            if (!patches.emplace_back().load(d,inv.basis.transposed())) return false;
        }
        return !patches.empty();
    }
    bool append_patches(Array palette, const Points &p) const {
        int base = palette.size();
        if (patches.empty() || (twist && patches.size()<36)) return false;
        for (const auto &patch : patches) if (patch.last>=p.size()) return false;
        for (const auto &patch : patches) palette.append(patch.frame(p)*patch.inverse);
        if (!twist) return true;
        // Forked rails share row twist, then follow the next row around fixed pivots.
        for (int i : {3,5,6,7,9,10}) {
            Transform3D joint = palette[base+i], mid = palette[base+(i<6 ? 4 : 8)];
            Vector3 r = patches[i].rest, pivot = joint.xform(r);
            joint.basis = joint.basis.slerp(mid.basis,i<6 ? .5f : (i==6 || i==10 ? .65f : .4f));
            joint.origin = pivot-joint.basis.xform(r);
            palette[base+i] = joint;
        }
        for (int i=6; i<31; ++i) {
            Transform3D joint = palette[base+i], child = palette[base+i+5];
            Vector3 r = patches[i].rest, end = patches[i+5].rest;
            Vector3 pivot = joint.xform(r), seg = child.xform(end)-pivot;
            if ((end-r).length_squared()<1e-8 || seg.length_squared()<1e-8) continue;
            Vector3 a = joint.basis.xform(end-r).normalized(), b = seg.normalized();
            if (a.dot(b)<.9999 && a.dot(b)>-.999) {
                Quaternion q = Quaternion().slerp(Quaternion(a,b),i<11 ? .55f : .92f);
                joint.basis = (Basis(q)*joint.basis).orthonormalized();
                joint.origin = pivot-joint.basis.xform(r);
                palette[base+i] = joint;
            }
        }
        return true;
    }

private:
    Ids sections, anchors, particles;
    struct Cluster {
        Ids ids, tris;
        PackedFloat32Array weights;
        int next, prev, parent, index;
        float sign;
        Vector3 fallback;
        Transform3D inverse;
        Basis relative;
    };
    std::vector<Cluster> clusters;
    std::vector<Basis> bases;
public:
    bool configure_particles(Ids s, Ids a, Ids p) {
        if (s.is_empty() || s.size()!=a.size() || s.size()!=p.size()) return false;
        for (int i=0; i<s.size(); ++i)
            if (std::min({s[i],a[i],p[i]})<0) return false;
        sections=s;
        anchors=a;
        particles=p;
        return true;
    }
    Array particle_palette(Array body, Array points, Array targets, Array enabled) const {
        Array output = body.duplicate();
        int last = -1;
        bool active = false;
        Points p, t;
        for (int i=0; i<sections.size(); ++i) {
            int s = sections[i], id = particles[i];
            if (anchors[i]>=body.size() || s>=enabled.size()) return {};
            if (last!=s) {
                last=s;
                active=enabled[s];
                if (active) {
                    if (s>=points.size() || s>=targets.size()) return {};
                    p=points[s];
                    t=targets[s];
                }
            }
            Transform3D pose = body[anchors[i]];
            if (active) {
                if (id>=p.size() || id>=t.size()) return {};
                pose.origin += p[id]-t[id];
            }
            output.append(pose);
        }
        return output;
    }
    bool configure_clusters(Array data) {
        clusters.clear();
        bases.resize(data.size());
        for (int i=0; i<data.size(); ++i) {
            Dictionary d = data[i];
            Cluster c{d["ids"],d["tris"],d["w"],int(d["chain_next"]),int(d["chain_prev"]),
                int(d["local_parent"]),int(d["global_index"]),float(d["normal_sign"]),
                d["fallback_z"],d["rest_inv"],d["rest_rel_rot"]};
            if (c.ids.size()!=c.weights.size() || c.parent>=i || c.index<0 ||
                    std::max(c.next,c.prev)>=data.size()) return false;
            clusters.push_back(c);
        }
        return !clusters.empty();
    }
    Points cluster_positions(const Points &p) const {
        Points pos;
        pos.resize(clusters.size());
        int i=0;
        for (const auto &c : clusters) {
            Vector3 v;
            for (int j=0; j<c.ids.size(); ++j) {
                int k=c.ids[j];
                if (k>=0 && k<p.size()) v+=p[k]*c.weights[j];
            }
            pos.set(i++,v);
        }
        return pos;
    }
    Transform3D cluster_frame(int i,const Points &p,const Points &pos,int next,int prev,
                              const Ids &tris,float sign,Vector3 fallback) const {
        if (i<0 || std::max({i,next,prev})>=pos.size()) return {};
        Vector3 y;
        if (next>=0) y=pos[next]-pos[i];
        else if (prev>=0) y=pos[i]-pos[prev];
        y = y.length_squared()>1e-8 ? y.normalized() : Vector3(0,-1,0);
        Vector3 z = normal(p,tris)*sign;
        if (z.length_squared()<1e-10) z=fallback;
        Vector3 x=y.cross(z);
        if (x.length_squared()<1e-8)
            x=y.cross(Math::abs(y.x)<.9 ? Vector3(1,0,0) : Vector3(0,0,1));
        x.normalize();
        return Transform3D(Basis(x,y,x.cross(y).normalized()),pos[i]);
    }
    bool apply_clusters(Array palette,const Points &p,const Points &pos,float limit) {
        if (pos.size()!=int(clusters.size())) return false;
        int i=0;
        for (const auto &c : clusters) {
            if (c.index>=palette.size()) return false;
            Transform3D frame=cluster_frame(i,p,pos,c.next,c.prev,c.tris,c.sign,c.fallback);
            if (limit<179.9 && c.parent>=0)
                frame.basis=limited(frame.basis,bases[c.parent]*c.relative,std::max(1.f,limit));
            bases[i++]=frame.basis;
            Transform3D result=frame*c.inverse;
            palette[c.index]=result.is_finite() ? result : Transform3D();
        }
        return true;
    }
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("triangle_pose", "points", "targets", "triangle", "bary", "animated", "limit_rad"), &EzClothBoneMap::triangle_pose);
        ClassDB::bind_method(D_METHOD("segment_frame", "head", "tail", "side", "origin"), &EzClothBoneMap::segment_frame);
        ClassDB::bind_method(D_METHOD("configure_segments", "chains", "shared_grid", "center", "follow"), &EzClothBoneMap::configure_segments);
        ClassDB::bind_method(D_METHOD("segment_poses", "points", "offsets", "anchor", "roots", "limit"), &EzClothBoneMap::segment_poses);
        ClassDB::bind_method(D_METHOD("patch_normal", "points", "triangles"), &EzClothBoneMap::patch_normal);
        ClassDB::bind_method(D_METHOD("patch_frame", "patch", "points", "fallback"), &EzClothBoneMap::patch_frame);
        ClassDB::bind_method(D_METHOD("configure_patches", "patches", "twist"), &EzClothBoneMap::configure_patches);
        ClassDB::bind_method(D_METHOD("append_patches", "palette", "points"), &EzClothBoneMap::append_patches);
        ClassDB::bind_method(D_METHOD("configure_particles", "sections", "anchors", "particle_ids"), &EzClothBoneMap::configure_particles);
        ClassDB::bind_method(D_METHOD("particle_palette", "body", "points", "targets", "enabled"), &EzClothBoneMap::particle_palette);
        ClassDB::bind_method(D_METHOD("configure_clusters", "bones"), &EzClothBoneMap::configure_clusters);
        ClassDB::bind_method(D_METHOD("cluster_positions", "points"), &EzClothBoneMap::cluster_positions);
        ClassDB::bind_method(D_METHOD("cluster_frame", "index", "points", "positions", "next", "prev", "triangles", "sign", "fallback"), &EzClothBoneMap::cluster_frame);
        ClassDB::bind_method(D_METHOD("apply_clusters", "palette", "points", "positions", "limit"), &EzClothBoneMap::apply_clusters);
    }
};
} // namespace godot
