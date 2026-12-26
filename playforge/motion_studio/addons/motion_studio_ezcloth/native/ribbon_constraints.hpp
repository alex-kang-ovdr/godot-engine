#pragma once
#include "collision_set.hpp"

namespace godot {
// A shared position buffer lets independent ribbon solvers exchange contacts
// before finish_projection commits each solver's final positions and history.
class EzClothRibbonConstraints : public RefCounted {
    GDCLASS(EzClothRibbonConstraints, RefCounted)
    using Segment=EzClothCollisionSet::Segment;
    struct Edge { int a,b; Vector3 direction; float length,angle; };
    struct Rail { std::vector<Edge> edges; std::vector<int> locks; };
    struct Pair { int a,b,c,d; Vector3 fallback; float gap; };
    struct Contact { int id; float radius; bool segments; };
    std::vector<Rail> rails;
    std::vector<Pair> pairs;
    std::vector<Contact> contacts;
    std::vector<Segment> segments;
    PackedVector3Array rest;
    PackedFloat32Array weights;
    PackedByteArray contact_mask;
    Vector3 center;
    static Vector3 cone(Vector3 d,Vector3 ref,float limit) {
        if (d.is_zero_approx() || ref.is_zero_approx()) return ref.normalized();
        d.normalize();
        ref.normalize();
        float angle=std::acos(std::clamp(float(d.dot(ref)),-1.f,1.f));
        if (angle<=limit || angle<1.e-5f) return d;
        return Quaternion().slerp(Quaternion(ref,d),limit/angle).xform(ref).normalized();
    }
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("configure","rest","inverse_mass","center","radii","segment_mask"),&EzClothRibbonConstraints::configure);
        ClassDB::bind_method(D_METHOD("add_rail","indices","angles","lock_count"),&EzClothRibbonConstraints::add_rail);
        ClassDB::bind_method(D_METHOD("set_pairs","indices","directions_and_gaps"),&EzClothRibbonConstraints::set_pairs);
        ClassDB::bind_method(D_METHOD("read_contact_mask"),&EzClothRibbonConstraints::read_contact_mask);
        ClassDB::bind_method(D_METHOD("project","positions","endpoints"),&EzClothRibbonConstraints::project);
    }
public:
    bool configure(const PackedVector3Array &bind,const PackedFloat32Array &mass,Vector3 origin,
                   const PackedFloat32Array &radii,const PackedByteArray &mask) {
        int n=bind.size();
        if (!n || mass.size()!=n || radii.size()!=n || mask.size()!=n || !origin.is_finite()) return false;
        std::vector<Contact> next;
        for (int i=0;i<n;++i) {
            if (!bind[i].is_finite() || !std::isfinite(mass[i]) || mass[i]<0 ||
                !std::isfinite(radii[i]) || radii[i]<0) return false;
            if (mass[i]>0 && (radii[i]>0 || mask[i])) next.push_back({i,radii[i],mask[i]!=0});
        }
        contacts.swap(next);
        rest=bind; weights=mass; center=origin;
        rails.clear(); pairs.clear();
        return true;
    }
    // Angles describe a suffix of the rail. The first edge follows bind
    // direction, subsequent cones follow the previous edge's rotation.
    bool add_rail(const PackedInt32Array &ids,const PackedFloat32Array &angles,int locks) {
        int n=ids.size();
        if (n<2 || angles.is_empty() || angles.size()>=n || locks<0 || locks>=n) return false;
        Rail rail;
        for (int i=0;i<n;++i) {
            if (ids[i]<0 || ids[i]>=rest.size()) return false;
            if (i<locks) rail.locks.push_back(ids[i]);
        }
        for (int j=0;j<angles.size();++j) {
            if (!std::isfinite(angles[j]) || angles[j]<0) return false;
            int k=n-1-angles.size()+j, a=ids[k], b=ids[k+1];
            Vector3 d=rest[b]-rest[a];
            float len=d.length();
            if (len>=1.e-5f) rail.edges.push_back({a,b,d/len,len,angles[j]});
        }
        rails.push_back(std::move(rail));
        return true;
    }
    bool set_pairs(const PackedInt32Array &ids,const PackedVector4Array &data) {
        if (ids.size()!=4*data.size()) return false;
        for (int i=0;i<ids.size();++i) if (ids[i]<0 || ids[i]>=rest.size()) return false;
        std::vector<Pair> next;
        for (int j=0;j<data.size();++j) {
            auto v=data[j];
            if (!v.is_finite() || v.w<0) return false;
            int i=j*4;
            next.push_back({ids[i],ids[i+1],ids[i+2],ids[i+3],Vector3(v.x,v.y,v.z),float(v.w)});
        }
        pairs.swap(next);
        return true;
    }
    // Each endpoint pair is (start.xyz, radius), (end.xyz, unused), in metres.
    PackedByteArray read_contact_mask() const { return contact_mask; }
    PackedVector3Array project(PackedVector3Array positions,const PackedVector4Array &ends) {
        if (rest.is_empty() || positions.size()!=rest.size() || ends.size()%2) return {};
        segments.clear();
        for (int i=0;i<ends.size();i+=2) {
            auto a=ends[i], b=ends[i+1];
            if (!a.is_finite() || !b.is_finite() || a.w<0) return {};
            segments.emplace_back(Vector3(a.x,a.y,a.z),Vector3(b.x,b.y,b.z),a.w);
        }
        Vector3 *p=positions.ptrw();
        for (int i=0;i<positions.size();++i) if (!p[i].is_finite()) return {};
        for (const Rail &rail:rails) {
            for (int id:rail.locks) p[id]=rest[id];
            Quaternion q;
            for (const Edge &e:rail.edges) {
                Vector3 d=cone(p[e.b]-p[e.a],q.xform(e.direction),e.angle);
                p[e.b]=p[e.a]+d*e.length;
                q=Quaternion(e.direction,d);
            }
        }
        for (const Pair &pair:pairs) {
            Vector3 d=(p[pair.c]+p[pair.d])*0.5f-(p[pair.a]+p[pair.b])*0.5f;
            if (d.length_squared()>=pair.gap*pair.gap) continue;
            float dist=d.length();
            Vector3 push=(dist>0.0005f ? d/dist : pair.fallback)*((pair.gap-dist)*0.45f);
            if (weights[pair.a]>0) p[pair.a]-=push;
            if (weights[pair.b]>0) p[pair.b]-=push;
            if (weights[pair.c]>0) p[pair.c]+=push;
            if (weights[pair.d]>0) p[pair.d]+=push;
        }
        contact_mask.resize(positions.size());
        contact_mask.fill(0);
        for (const Contact &c:contacts) {
            Vector3 &point=p[c.id];
            const Vector3 before=point;
            if (c.radius>0) point=Segment(center,center,c.radius).project(point);
            if (c.segments) for (const auto &s:segments) point=s.project(point);
            if (point!=before) contact_mask.set(c.id,1);
        }
        return positions;
    }
};
} // namespace godot
