#pragma once
#include <array>
#include <map>
#include <vector>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/variant.hpp>

namespace godot {
// Area-weighted normal transport for a sparse triangle-mapped skinned surface.
// The renderer retains its authored split normals and tangent handedness.
class EzClothSurfaceFrame : public RefCounted {
    GDCLASS(EzClothSurfaceFrame, RefCounted)
    struct Vertex {
        Vector3 p;
        int joint[4], group, output;
        float weight[4], gain, u, v;
        int a,b,c;
    };
    struct Pair { Vector3 base, moved; };
    std::vector<Vertex> vertices;
    std::vector<std::array<int,3>> faces;
    std::vector<Pair> points, sums;
    std::vector<Transform3D> palette;
    PackedInt32Array joints;
    int limit=0, count=0;
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("bind_surface","arrays","links","lod","stride","samples"),&EzClothSurfaceFrame::bind_surface);
        ClassDB::bind_method(D_METHOD("bind_indices"),&EzClothSurfaceFrame::bind_indices);
        ClassDB::bind_method(D_METHOD("rotations","transforms","motion"),&EzClothSurfaceFrame::rotations);
    }
public:
    PackedInt32Array bind_indices() const { return joints; }
    // arrays: positions, authored normals, indices, skin joints and weights.
    bool bind_surface(const Array &arrays,const PackedFloat32Array &links,int lod,int stride,int samples) {
        limit=0; count=0;
        vertices.clear(); faces.clear(); joints.clear();
        if (arrays.size()!=5 || lod<0 || lod>2 || stride<2 || stride>samples || samples>65536) return false;
        PackedVector3Array pos=arrays[0], normals=arrays[1];
        PackedInt32Array idx=arrays[2], bones=arrays[3];
        PackedFloat32Array weights=arrays[4];
        const int n=pos.size();
        if (!n || normals.size()!=n || idx.size()%3 || bones.size()!=4*n || weights.size()!=4*n || links.size()!=4*n) return false;
        std::vector<int> remap(n,-1), outputs(n,-1);
        for(int i=0;i<n;++i) if(links[4*i+3]>0) outputs[i]=count++;
        std::map<int,int> used;
        std::map<std::array<int,6>,int> smooth;
        for(int t=0;t<idx.size();t+=3) {
            int ids[]={idx[t],idx[t+1],idx[t+2]};
            for(int i:ids) if(i<0 || i>=n) return false;
            if(outputs[ids[0]]<0 && outputs[ids[1]]<0 && outputs[ids[2]]<0) continue;
            std::array<int,3> face;
            for(int k=0;k<3;++k) {
                const int i=ids[k];
                if(remap[i]<0) {
                    Vertex x{};
                    x.p=pos[i]; x.output=outputs[i]; x.gain=links[i*4+3];
                    if(!x.p.is_finite() || !normals[i].is_finite() || !std::isfinite(x.gain)) return false;
                    // Weld UV duplicates only within the same smoothing group.
                    std::array<int,6> key;
                    for(int j=0;j<3;++j) {
                        if(std::abs(x.p[j])>1000 || std::abs(normals[i][j])>2) return false;
                        key[j]=std::lround(x.p[j]*100000);
                        key[j+3]=std::lround(normals[i][j]*1000);
                    }
                    x.group=smooth.emplace(key,int(smooth.size())).first->second;
                    for(int j=0;j<4;++j) {
                        int b=bones[4*i+j];
                        x.weight[j]=weights[4*i+j];
                        if(!std::isfinite(x.weight[j]) || x.weight[j]<0 || b<0) return false;
                        if(!x.weight[j]) continue;
                        auto entry=used.emplace(b,int(used.size()));
                        if(entry.second) joints.push_back(b);
                        x.joint[j]=entry.first->second;
                    }
                    if(x.output>=0) {
                        float code=links[i*4+lod];
                        // Above 127 the packed link uses 25 bits. The encoder
                        // clears bit zero so the float still represents it exactly.
                        if(!(code>=0 && code<33554432.f)) return false;
                        int link=int(code), dir=(link&65536)?-1:1;
                        x.a=(link>>17)+(dir<0?stride+1:0);
                        x.b=x.a+dir; x.c=x.a+dir*stride;
                        if(x.a>=samples || x.b>=samples || x.c>=samples) return false;
                        x.u=((link>>8)&255)/255.f; x.v=(link&255)/255.f;
                    }
                    remap[i]=vertices.size(); vertices.push_back(x);
                }
                face[k]=remap[i];
            }
            faces.push_back(face);
        }
        if(!count || faces.empty() || used.empty()) return false;
        points.resize(vertices.size()); sums.resize(smooth.size()); palette.resize(used.size());
        limit=samples;
        return true;
    }
    PackedByteArray rotations(const Array &transforms,const PackedVector3Array &motion) {
        if(!limit || motion.size()<limit || transforms.size()!=int(palette.size())) return {};
        for(int j=0;j<transforms.size();++j) palette[j]=transforms[j];
        const auto *d=motion.ptr();
        for(size_t i=0;i<vertices.size();++i) {
            const auto &x=vertices[i];
            Vector3 p;
            for(int j=0;j<4;++j) if(x.weight[j]) p+=palette[x.joint[j]].xform(x.p)*x.weight[j];
            points[i].base=p;
            points[i].moved=x.output<0?p:p+(d[x.a]*(1-x.u-x.v)+d[x.b]*x.u+d[x.c]*x.v)*x.gain;
        }
        std::fill(sums.begin(),sums.end(),Pair{});
        for(const auto &f:faces) {
            const auto &a=points[f[0]], &b=points[f[1]], &c=points[f[2]];
            auto n=(b.base-a.base).cross(c.base-a.base);
            auto m=(b.moved-a.moved).cross(c.moved-a.moved);
            for(int j:f) { auto &r=sums[vertices[j].group]; r.base+=n; r.moved+=m; }
        }
        PackedByteArray bytes;
        bytes.resize(((count+255)/256)*256*16);
        auto *out=reinterpret_cast<float*>(bytes.ptrw());
        for(const auto &x:vertices) if(x.output>=0) {
            const auto &s=sums[x.group];
            auto n=s.base.normalized(), m=s.moved.normalized();
            float w=1.f+n.dot(m);
            auto axis=n.cross(m);
            float inv=1.f/std::sqrt(std::max(1.e-12f,w*w+float(axis.length_squared())));
            auto *q=out+4*x.output;
            q[0]=axis.x*inv; q[1]=axis.y*inv; q[2]=axis.z*inv; q[3]=w*inv;
        }
        return bytes;
    }
};
}
