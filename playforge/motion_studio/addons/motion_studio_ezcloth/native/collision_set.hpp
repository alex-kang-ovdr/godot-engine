#pragma once
#include "hull_contact.hpp"
#include <algorithm>
#include <cmath>
#include <vector>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/variant.hpp>

namespace godot {
// World-space metres. Cook dictionaries once and update transforms once per
// animation frame, before any of the consumers step.
class EzClothCollisionSet : public RefCounted {
    GDCLASS(EzClothCollisionSet, RefCounted)
    enum Kind { SPHERE, CAPSULE, TAPER, BOX, PLANE, HULL };
    struct Shape {
        Kind kind;
        int source;
        Transform3D local, world;
        Vector3 extent;
        float radius, end_radius, height;
        bool inner;
        unsigned mask=0xffffffffu;
        ez::hull::Hull hull;
    };
    std::vector<Shape> shapes;
    std::vector<int> active[4];
    int drivers = 0;
    bool resolved = true;

    static Vector3 correction(const Shape &s, Vector3 point, float pad, Vector3 fallback) {
        const Basis &b = s.world.basis;
        Vector3 p = b.xform_inv(point-s.world.origin);
        if (s.kind == HULL) {
            ez::hull::Vec3 q{p.x,p.y,p.z};
            if (!ez::hull::project_sphere(q,q,pad,s.hull)) return {};
            return b.xform(Vector3(q.x,q.y,q.z)-p);
        }
        if (s.kind == PLANE)
            return b.get_column(1) * std::max(0.f, pad-float(p.y));
        if (s.kind == BOX) {
            Vector3 near = p.clamp(-s.extent,s.extent);
            Vector3 d = p-near;
            float dist = d.length();
            if (dist > 1.e-7f)
                return dist >= pad ? Vector3() : b.xform(d*((pad-dist)/dist));
            Vector3 gap = s.extent-p.abs();
            int axis = gap.min_axis_index();
            return b.get_column(axis) * ((p[axis]<0 ? -1.f : 1.f)*(gap[axis]+pad));
        }
        float r = s.radius;
        if (s.kind == CAPSULE || s.kind == TAPER) {
            // Closest point on the swept family of balls. A steep taper can
            // put the whole shape inside the larger endpoint sphere.
            float t = p.y + s.height*.5f;
            float slope = (s.end_radius-s.radius)/s.height;
            if (std::abs(slope) >= 1.f) t = slope>0 ? s.height : 0.f;
            else t += slope*std::sqrt((p.x*p.x+p.z*p.z)/(1.f-slope*slope));
            t = std::clamp(t,0.f,s.height);
            p.y -= t-s.height*.5f;
            r += t*slope;
        }
        float distance = p.length();
        float gap = (s.inner ? std::max(0.f,r-pad) : r+pad)-distance;
        if (s.inner ? gap>=0 : gap<=0) return {};
        return (distance > 1.e-7f ? b.xform(p/distance) : fallback)*gap;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("configure","colliders"), &EzClothCollisionSet::configure);
        ClassDB::bind_method(D_METHOD("set_driver_poses","poses"), &EzClothCollisionSet::set_driver_poses);
    }
public:
    static bool from_settings(const Dictionary &settings,Ref<EzClothCollisionSet> &out) {
        Variant list=settings.get("colliders",Array());
        if (list.get_type()!=Variant::ARRAY) return false;
        Ref<EzClothCollisionSet> next;
        if (!Array(list).is_empty()) {
            next.instantiate();
            if (!next->configure(Array(list))) return false;
        }
        out=next;
        return true;
    }
    static bool scalar(const Dictionary &d,const char *key,float fallback,float lo,float hi,float &out) {
        Variant v=d.get(key,fallback);
        if (v.get_type()!=Variant::INT && v.get_type()!=Variant::FLOAT) return false;
        out=float(v);
        return std::isfinite(out) && out>=lo && out<=hi;
    }
    static bool index(const Dictionary &d,const char *key,int fallback,int &out) {
        float v;
        if (!scalar(d,key,fallback,-1,65535,v) || v!=std::floor(v)) return false;
        out=int(v);
        return true;
    }
    static bool vector(const Dictionary &d,const char *key,Vector3 fallback,Vector3 &out) {
        Variant v=d.get(key,fallback);
        if (v.get_type()!=Variant::VECTOR3) return false;
        out=v;
        return out.is_finite() && out.length_squared()<1.e12f;
    }
    static bool frame_valid(const Transform3D &t) {
        return t.is_finite() && t.origin.length_squared()<1.e12f &&
               t.basis.determinant()>1.e-12f && t.basis.determinant()<1.e12f;
    }
    bool configure(const Array &list) {
        std::vector<Shape> next;
        int count=0;
        for (int i=0;i<list.size();++i) {
            if (list[i].get_type()!=Variant::DICTIONARY) return false;
            Dictionary d=list[i];
            Shape s{};
            Variant type=d.get("type",String());
            if (type.get_type()!=Variant::STRING) return false;
            String name=String(type).to_lower();
            if (name=="sphere") s.kind=SPHERE;
            else if (name=="capsule") s.kind=CAPSULE;
            else if (name=="taperedcapsule") s.kind=TAPER;
            else if (name=="box") s.kind=BOX;
            else if (name=="plane") s.kind=PLANE;
            else if (name=="hull") {
                s.kind=HULL;
                Variant raw=d.get("points",Variant());
                if (raw.get_type()!=Variant::PACKED_VECTOR3_ARRAY) return false;
                PackedVector3Array points=raw;
                int faces=0;
                if (!index(d,"planes",32,faces) || (faces!=16 && faces!=32 && faces!=64)) return false;
                using namespace ez::hull;
                std::vector<ez::hull::Vec3> cloud;
                for (int j=0;j<points.size();++j) {
                    const auto p=points[j];
                    if (!p.is_finite()) return false;
                    cloud.push_back({p.x,p.y,p.z});
                }
                if (!s.hull.build(cloud,faces==64?ez::hull::Kind::Kd64:faces==32?ez::hull::Kind::Kd32:ez::hull::Kind::Kd16)) return false;
            } else return false;
            int mask;
            if (!index(d,"lod_mask",15,mask) || mask<0) return false;
            s.mask=unsigned(mask);
            Variant t=d.get("transform",Transform3D()), inner=d.get("inner",false);
            if (t.get_type()!=Variant::TRANSFORM3D || inner.get_type()!=Variant::BOOL ||
                !index(d,"source",-1,s.source)) return false;
            s.local=t;
            s.inner=bool(inner);
            if (!frame_valid(s.local) || (s.inner && s.kind!=SPHERE)) return false;
            s.local.basis=s.local.basis.orthonormalized();
            s.world=s.local;
            if (s.kind==BOX && (!vector(d,"halfExtents",{},s.extent) ||
                s.extent[s.extent.min_axis_index()]<=0)) return false;
            if (s.kind<=TAPER && !scalar(d,"radius",-1,0,100,s.radius)) return false;
            s.end_radius=s.radius;
            if (s.kind==TAPER && !scalar(d,"endRadius",-1,0,100,s.end_radius)) return false;
            if ((s.kind==TAPER || s.kind==CAPSULE) &&
                !scalar(d,"height",-1,1.e-6f,1000,s.height)) return false;
            count=std::max(count,s.source+1);
            next.push_back(std::move(s));
        }
        shapes.swap(next);
        for (int l=0;l<4;++l) {
            active[l].clear();
            for (int i=0;i<int(shapes.size());++i)
                if (shapes[i].mask & (1u<<l)) active[l].push_back(i);
        }
        drivers=count;
        resolved=!drivers;
        return true;
    }
    bool set_driver_poses(const Array &poses) {
        if (poses.size()<drivers) return false;
        for (const Shape &s:shapes) if (s.source>=0 &&
            (poses[s.source].get_type()!=Variant::TRANSFORM3D ||
             !frame_valid(Transform3D(poses[s.source])))) return false;
        for (Shape &s:shapes) if (s.source>=0) {
            s.world=Transform3D(poses[s.source])*s.local;
            s.world.basis=s.world.basis.orthonormalized();
        }
        resolved=true;
        return true;
    }
    bool ready() const { return resolved; }
    bool empty() const { return shapes.empty(); }
    Vector3 project_lod(Vector3 p,float radius,int level) const {
        if (level<0) return project(p,radius);
        if (level<4) for (int i:active[level]) p+=correction(shapes[i],p,radius,Vector3(1,0,0));
        return p;
    }
    Vector3 project(Vector3 p,float radius,Vector3 fallback=Vector3(1,0,0)) const {
        for (const Shape &s:shapes) p+=correction(s,p,radius,fallback);
        return p;
    }
};
} // namespace godot
