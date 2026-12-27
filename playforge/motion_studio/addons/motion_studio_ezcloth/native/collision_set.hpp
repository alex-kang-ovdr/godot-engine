#pragma once
#include "hull_contact.hpp"
#include <algorithm>
#include <cmath>
#include <vector>
#include <tuple>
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
        Transform3D local, world, previous;
        Vector3 extent;
        float radius, end_radius, height;
        bool inner;
        Vector3 bounds;
        void update_bounds() {
            const Basis &b=world.basis;
            if (kind==BOX) {
                bounds=b.get_column(0).abs()*extent.x + b.get_column(1).abs()*extent.y +
                       b.get_column(2).abs()*extent.z;
            } else if (kind<=TAPER) {
                const float r=std::max(radius,end_radius);
                bounds=Vector3(r,r,r)+b.get_column(1).abs()*(height*.5f);
            }
        }
        bool outside(Vector3 p,float pad) const {
            if (kind>BOX || inner) return false;
            const Vector3 d=p-world.origin;
            pad+=1.e-6f;
            return std::abs(d.x)>bounds.x+pad || std::abs(d.y)>bounds.y+pad ||
                   std::abs(d.z)>bounds.z+pad;
        }
        bool pinch_enabled=true, vcp_enabled=true;
        int pinch_priority=0;
        unsigned mask=0xffffffffu;
        ez::hull::Hull hull;
    };
    std::vector<Shape> shapes;
    std::vector<int> active[4];
    // Index 4 is the unmasked path. The real-particle lists stay independent.
    std::vector<int> vcp[5];
    void rebuild_vcp() {
        for (auto &ids:vcp) ids.clear();
        for (int i=0;i<int(shapes.size());++i) if (shapes[i].vcp_enabled) {
            vcp[4].push_back(i);
            for (int l=0;l<4;++l) if (shapes[i].mask & (1u<<l)) vcp[l].push_back(i);
        }
    }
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

    // Two endpoint bones per strip span. Adjacent endpoints share a row
    // translation even when their rotations or cut lip offsets differ.
    struct Sample { Vector3 rest; int a,b; float u,v; };
    std::vector<Sample> samples;
    void bind_strip(const PackedVector3Array &vertices,const PackedInt32Array &bones,
                    const PackedFloat32Array &weights,int count) {
        samples.clear();
        if (bones.size()!=4*vertices.size() || weights.size()!=bones.size()) return;
        for (int i=0;i<vertices.size();++i) {
            const int k=4*i, a=bones[k], b=bones[k+1];
            if (a<0 || b<0 || a>=count || b>=count || weights[k+2] || weights[k+3]) continue;
            samples.push_back({vertices[i],a,b,weights[k],weights[k+1]});
        }
        // UV seams and flat-shaded faces often repeat the same contact.
        auto key=[](const Sample &s) { return std::tie(s.a,s.b,s.u,s.v,s.rest.x,s.rest.y,s.rest.z); };
        std::sort(samples.begin(),samples.end(),[&](const Sample &a,const Sample &b){ return key(a)<key(b); });
        samples.erase(std::unique(samples.begin(),samples.end(),[&](const Sample &a,const Sample &b){
            return key(a)==key(b);
        }),samples.end());
    }

    PackedFloat32Array project_strip(const Array &poses,Vector3 normal,float pad,float max_step) const {
        const int count=poses.size();
        PackedFloat32Array result;
        if (!count || count%2 || normal.is_zero_approx()) return result;
        normal.normalize();
        std::vector<Transform3D> skin(count);
        for (int i=0;i<count;++i) skin[i]=poses[i];
        result.resize(count/2+1);
        result.fill(0);
        float *shift=result.ptrw();
        // Solve unilateral contact along the garment normal. Keep row zero
        // pinned. Recheck after shared rows move against overlapping shapes.
        for (int pass=0;pass<4;++pass) {
            bool moved=false;
            for (const auto &v:samples) {
                if (v.a>=count || v.b>=count) continue;
                int a=(v.a+1)/2, b=(v.b+1)/2;
                float free_weight=(a?v.u:0.f)+(b?v.v:0.f);
                if (free_weight<1.e-4f) continue;
                Vector3 p=skin[v.a].xform(v.rest)*v.u+skin[v.b].xform(v.rest)*v.v;
                float depth=shift[a]*v.u+shift[b]*v.v;
                p+=normal*depth;
                for (const Shape &s:shapes) {
                    if (s.inner || s.kind>BOX || s.outside(p,pad)) continue;
                    if (correction(s,p,pad,normal).length_squared()<1.e-12f) continue;
                    // Support distance along the strip normal bounds the exit
                    // for a rotated box as well as a tapered or round shape.
                    float lo=0, hi=(s.world.origin-p).dot(normal)+pad;
                    if (s.kind==BOX) {
                        hi+=s.world.basis.xform_inv(normal).abs().dot(s.extent);
                    } else if (s.kind==SPHERE) {
                        hi+=s.radius;
                    } else {
                        const float h=s.world.basis.get_column(1).dot(normal)*s.height*.5f;
                        hi+=std::max(s.radius-h,s.end_radius+h);
                    }
                    for (int k=0;k<10;++k) {
                        float mid=(lo+hi)*.5f;
                        if (correction(s,p+normal*mid,pad,normal).length_squared()>0) lo=mid;
                        else hi=mid;
                    }
                    const float target=(depth+hi+.00001f)/free_weight;
                    if (a) shift[a]=std::max(shift[a],target);
                    if (b) shift[b]=std::max(shift[b],target);
                    moved=true;
                    break;
                }
            }
            if (!moved) break;
            // Spread a large contact across connected rows to avoid a sharp fold.
            if (max_step>0) {
                for (int i=count/2-1;i>0;--i) shift[i]=std::max(shift[i],shift[i+1]-max_step);
                for (int i=2;i<=count/2;++i) shift[i]=std::max(shift[i],shift[i-1]-max_step);
            }
        }
        return result;
    }

    // Display samples use the solver's capsule encoding (two xyz/radius rows).
    // A previous sample selects swept mode, with one shared or one per-point capsule.
    struct SampleHit { Vector3 offset; float depth; };
    static SampleHit sample_hit(Vector3 p, Vector4 a, Vector4 b) {
        const Vector3 start(a.x,a.y,a.z), axis=Vector3(b.x,b.y,b.z)-start;
        const float sq=axis.length_squared();
        const float t=sq>1e-12f ? std::clamp(float((p-start).dot(axis)/sq),0.f,1.f) : 0.f;
        const Vector3 offset=p-start-axis*t;
        return {offset,float(a.w+(b.w-a.w)*t-offset.length())};
    }
    PackedVector3Array project_samples(PackedVector3Array points,const PackedVector4Array &caps,
            const PackedVector3Array &prior,const PackedVector4Array &old,float margin,float gain,float limit) const {
        const bool swept=!prior.is_empty();
        if (caps.is_empty() || caps.size()%2 || !std::isfinite(margin+gain+limit) ||
            margin<0 || gain<0 || limit<0 || (swept && (prior.size()!=points.size() ||
            old.size()!=caps.size() || (caps.size()!=2 && caps.size()!=2*points.size())))) return {};
        for (const auto &rows:{&caps,&old}) for (int64_t i=0;i<rows->size();++i)
            if (!(*rows)[i].is_finite() || (*rows)[i].w<0) return {};
        for (int64_t i=0;i<points.size();++i) {
            const Vector3 p=points[i];
            if (!p.is_finite() || (swept && !prior[i].is_finite())) return {};
            SampleHit best{Vector3(),-margin};
            if (!swept) {
                for (int64_t j=0;j<caps.size();j+=2) {
                    const auto hit=sample_hit(p,caps[j],caps[j+1]);
                    if (hit.depth>best.depth) best=hit;
                }
            } else {
                const int64_t j=caps.size()==2 ? 0 : 2*i;
                const auto a=sample_hit(prior[i],old[j],old[j+1]), b=sample_hit(p,caps[j],caps[j+1]);
                const Vector3 travel=b.offset-a.offset;
                if (a.depth>=0 || b.depth>=0 || travel.length_squared()<1e-4f) continue;
                const float t=-a.offset.dot(travel)/travel.length_squared();
                if (t<=0 || t>=1) continue;
                // Confirm the closest relative approach against the interpolated taper.
                best=sample_hit(prior[i].lerp(p,t),old[j].lerp(caps[j],t),old[j+1].lerp(caps[j+1],t));
                if (best.depth<=0) continue;
                best.depth=(best.depth+margin)/t-margin;
            }
            if (best.depth> -margin && best.offset.length_squared()>1e-14f)
                points.set(i,p+best.offset.normalized()*std::min(limit,(best.depth+margin)*gain));
        }
        return points;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("project_samples","points","capsules","prior","old_capsules","margin","gain","limit"),
                &EzClothCollisionSet::project_samples);
        ClassDB::bind_method(D_METHOD("bind_strip","vertices","bones","weights","count"), &EzClothCollisionSet::bind_strip);
        ClassDB::bind_method(D_METHOD("project_strip","poses","normal","pad","max_step"), &EzClothCollisionSet::project_strip);
        ClassDB::bind_method(D_METHOD("set_vcp_enabled","index","enabled"), &EzClothCollisionSet::set_vcp_enabled);
        ClassDB::bind_method(D_METHOD("is_vcp_enabled","index"), &EzClothCollisionSet::is_vcp_enabled);
        ClassDB::bind_method(D_METHOD("get_vcp_count","level"), &EzClothCollisionSet::get_vcp_count, DEFVAL(-1));
        ClassDB::bind_method(D_METHOD("configure","colliders"), &EzClothCollisionSet::configure);
        ClassDB::bind_method(D_METHOD("set_driver_poses","poses"), &EzClothCollisionSet::set_driver_poses);
        ClassDB::bind_method(D_METHOD("get_hull_edges","index"), &EzClothCollisionSet::get_hull_edges);
        ClassDB::bind_method(D_METHOD("get_hull_triangles","index"), &EzClothCollisionSet::get_hull_triangles);
    }
public:
    // Local line pairs for debug drawing. Clip each plane intersection to the
    // cooked hull once, so the viewer need only transform the cached edges.
    PackedVector3Array get_hull_edges(int index) const { return hull_geometry(index,false); }
    PackedVector3Array get_hull_triangles(int index) const { return hull_geometry(index,true); }
private:
    PackedVector3Array hull_geometry(int index,bool solid) const {
        PackedVector3Array edges;
        if (index<0 || index>=int(shapes.size()) || shapes[index].kind!=HULL) return edges;
        const auto &planes=shapes[index].hull.planes;
        std::vector<std::vector<int>> faces(solid ? planes.size() : 0);
        auto normal=[](const ez::hull::Plane &p) { return Vector3(p.normal.x,p.normal.y,p.normal.z); };
        for (size_t i=0;i<planes.size();++i) for (size_t j=0;j<i;++j) {
            const Vector3 a=normal(planes[i]), b=normal(planes[j]), d=a.cross(b);
            if (d.length_squared()<1.e-10f) continue;
            const Vector3 p=(b.cross(d)*planes[i].offset+d.cross(a)*planes[j].offset)/d.length_squared();
            float lo=-INFINITY, hi=INFINITY;
            for (const auto &plane:planes) {
                const Vector3 n=normal(plane);
                const float k=n.dot(d), gap=plane.offset-n.dot(p);
                if (std::abs(k)<1.e-6f) {
                    if (gap < -1.e-6f) { hi=lo; break; }
                } else if (k>0) hi=std::min(hi,gap/k);
                else lo=std::max(lo,gap/k);
                if (lo>=hi) break;
            }
            if (hi-lo>1.e-5f && std::isfinite(lo) && std::isfinite(hi)) {
                if (solid) {
                    faces[i].push_back(int(edges.size()));
                    faces[j].push_back(int(edges.size()));
                }
                edges.push_back(p+d*lo);
                edges.push_back(p+d*hi);
            }
        }
        if (!solid) return edges;
        // Fan each face from its centroid using only its own clipped edges.
        PackedVector3Array triangles;
        for (size_t j=0;j<faces.size();++j) {
            const auto &face=faces[j];
            if (face.size()<3) continue;
            const Vector3 n=normal(planes[j]);
            Vector3 center;
            for (int i:face) center+=edges[i]+edges[i+1];
            center/=float(2*face.size());
            for (int i:face) {
                const bool flip=(edges[i]-center).cross(edges[i+1]-center).dot(n)>0;
                triangles.push_back(center);
                triangles.push_back(edges[i+int(flip)]);
                triangles.push_back(edges[i+int(!flip)]);
            }
        }
        return triangles;
    }
public:
    // Endpoint-driven contacts for deforming segments in simulation space.
    // Coincident endpoints represent a sphere. Cache once per driver update.
    struct Segment {
        Vector3 a, axis;
        float radius, inverse;
        Segment(Vector3 start,Vector3 end,float r):a(start),axis(end-start),radius(r) {
            const float sq=axis.length_squared();
            inverse=sq<1.e-8f ? 0.f : 1.f/sq;
        }
        Vector3 closest(Vector3 p) const {
            return a+axis*std::clamp(float((p-a).dot(axis))*inverse,0.f,1.f);
        }
        Vector3 project(Vector3 p) const {
            const Vector3 c=closest(p), d=p-c;
            const float sq=d.length_squared();
            if (sq>=radius*radius || sq<=1.e-8f) return p;
            return c+(d/std::sqrt(sq))*radius;
        }
    };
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
            Variant pinch=d.get("pinchEnabled",true);
            if (pinch.get_type()!=Variant::BOOL || !index(d,"pinchPriority",0,s.pinch_priority)) return false;
            s.pinch_enabled=bool(pinch);
            const Variant enabled=d.get("virtualCollisionPointCollisionEnabled",true);
            if (enabled.get_type()!=Variant::BOOL) return false;
            s.vcp_enabled=bool(enabled);
            if (!frame_valid(s.local) || (s.inner && s.kind!=SPHERE)) return false;
            s.local.basis=s.local.basis.orthonormalized();
            s.previous=s.world=s.local;
            if (s.kind==BOX && (!vector(d,"halfExtents",{},s.extent) ||
                s.extent[s.extent.min_axis_index()]<=0)) return false;
            if (s.kind<=TAPER && !scalar(d,"radius",-1,0,100,s.radius)) return false;
            s.end_radius=s.radius;
            if (s.kind==TAPER && !scalar(d,"endRadius",-1,0,100,s.end_radius)) return false;
            if ((s.kind==TAPER || s.kind==CAPSULE) &&
                !scalar(d,"height",-1,1.e-6f,1000,s.height)) return false;
            count=std::max(count,s.source+1);
            s.update_bounds();
            next.push_back(std::move(s));
        }
        shapes.swap(next);
        for (int l=0;l<4;++l) {
            active[l].clear();
            for (int i=0;i<int(shapes.size());++i)
                if (shapes[i].mask & (1u<<l)) active[l].push_back(i);
        }
        rebuild_vcp();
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
            s.previous=s.world;
            s.world=Transform3D(poses[s.source])*s.local;
            s.world.basis=s.world.basis.orthonormalized();
            s.update_bounds();
            if (!resolved) s.previous=s.world;
        }
        resolved=true;
        return true;
    }
    bool ready() const { return resolved; }
    bool set_vcp_enabled(int index,bool enabled) {
        if (index<0 || index>=int(shapes.size())) return false;
        if (shapes[index].vcp_enabled!=enabled) {
            shapes[index].vcp_enabled=enabled;
            rebuild_vcp();
        }
        return true;
    }
    bool is_vcp_enabled(int index) const {
        return index>=0 && index<int(shapes.size()) && shapes[index].vcp_enabled;
    }
    int get_vcp_count(int level=-1) const {
        return level>=4 ? 0 : int(vcp[level<0 ? 4 : level].size());
    }
    bool empty() const { return shapes.empty(); }
    // Travel is displacement per step in the same space as the driven shapes.
    // Constrain relative velocity without turning the depenetration into a kick.
    Vector3 project_sliding(Vector3 p,float radius,int level,Vector3 &travel,float drag) const {
        bool ignored;
        return project_filtered(p,radius,level,travel,drag,false,-1.f,ignored);
    }

    // Resolve overlaps against the original query point. Testing against the
    // already corrected position makes the winner depend on traversal order.
    Vector3 project_filtered(Vector3 p,float radius,int level,Vector3 &travel,float drag,
                             bool history,float pinch_radius,bool &pinched,bool virtual_point=false) const {
        pinched=false;
        const Vector3 query=p;
        if (level>=4) return p;
        const auto *ids=virtual_point ? &vcp[level<0 ? 4 : level] : (level<0 ? nullptr : &active[level]);
        const int count=ids ? int(ids->size()) : int(shapes.size());
        auto at=[&](int n)->const Shape& { return shapes[ids ? (*ids)[n] : n]; };
        auto suppressed=[&](int n) {
            const Shape &s=at(n);
            if (pinch_radius<0 || !s.pinch_enabled) return false;
            const Vector3 a=correction(s,query,radius+pinch_radius,Vector3(1,0,0));
            if (a.length_squared()<1.e-16f) return false;
            for (int m=0;m<count;++m) {
                const Shape &other=at(m);
                if (m==n || !other.pinch_enabled || other.pinch_priority<s.pinch_priority ||
                    (other.pinch_priority==s.pinch_priority && m>n)) continue;
                const Vector3 b=correction(other,query,radius+pinch_radius,Vector3(1,0,0));
                if (a.dot(b)<0) return true;
            }
            return false;
        };
        for (int i=0;i<count;++i) {
            const Shape &s=at(i);
            // Query the corrected point, since a preceding shape can push it
            // into this one. Pinch suppression also tests the original point.
            if (s.outside(p,radius) && (pinch_radius<0 || s.outside(query,radius+pinch_radius))) continue;
            const Vector3 push=correction(s,p,radius,Vector3(1,0,0));
            if (push.length_squared()<1.e-16f && pinch_radius<0) continue;
            if (suppressed(i)) { pinched=true; continue; }
            if (push.length_squared()<1.e-16f) continue;
            p+=push;
            const Vector3 normal=push.normalized();
            Vector3 surface;
            if (s.source>=0) {
                const Vector3 local=s.world.xform_inv(p);
                surface=(p-s.previous.xform(local)).limit_length(radius);
            }
            const Vector3 relative=travel-surface;
            const float speed=relative.dot(normal);
            const Vector3 tangent=relative-normal*speed;
            if (history) {
                // The normal projection changes current position; friction
                // changes only previous position in the surface frame.
                travel+=push-tangent*drag;
            } else {
                if (drag>0) {
                    p-=(tangent*drag).limit_length(radius);
                    p+=correction(s,p,radius,normal);
                }
                travel=surface+tangent*(1.f-drag)+normal*std::max(0.f,speed);
            }
        }
        return p;
    }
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
