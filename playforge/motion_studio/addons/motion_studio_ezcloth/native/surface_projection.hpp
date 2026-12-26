#pragma once
#include "surface.hpp"
#include <cstring>

namespace ez {

// Keep mesh-specific work buffers away from the character and free-sheet solvers.
// Rebuild on configure: topology, inverse masses, travel and radius are constant.
// Targets and collider poses change every frame.
class SurfaceProjection {
    using V4 = btClothSimd::VectorRegister4Float;
    using XYZ = btClothSimd::FVector3x4;
    struct alignas(16) Offset {
        float v[4];
        float &operator[](int k) { return v[k]; }
        float operator[](int k) const { return v[k]; }
    };
    std::vector<Offset> delta,targets;

    // Each 16-byte load stays inside one padded vertex.
    static XYZ gather(const int *ids,const Offset *x) {
#if defined(__SSE2__) || defined(_M_X64)
        __m128 a=_mm_load_ps(x[ids[0]].v), b=_mm_load_ps(x[ids[1]].v);
        __m128 c=_mm_load_ps(x[ids[2]].v), d=_mm_load_ps(x[ids[3]].v);
        _MM_TRANSPOSE4_PS(a,b,c,d);
        return {{V4{a},V4{b},V4{c}}};
#else
        return XYZ::Gather(ids,x);
#endif
    }
    static void scatter(const int *ids,Offset *x,const XYZ &p) {
#if defined(__SSE2__) || defined(_M_X64)
        __m128 a=p[0].Value,b=p[1].Value,c=p[2].Value,d=_mm_setzero_ps();
        _MM_TRANSPOSE4_PS(a,b,c,d);
        _mm_store_ps(x[ids[0]].v,a); _mm_store_ps(x[ids[1]].v,b);
        _mm_store_ps(x[ids[2]].v,c); _mm_store_ps(x[ids[3]].v,d);
#else
        p.Scatter(ids,x,15);
#endif
    }
    struct Plane {
        XYZ normal;
        V4 bound,room;
    };
    struct Group {
        int ids[4];
        V4 travel,travel_sq,reach;
        size_t end;
    };
    struct Batch {
        int a[4],b[4];
        V4 share;
        XYZ span;
        V4 rest,limit,limit_sq;
    };
    std::vector<Plane> planes;
    std::vector<Group> groups;
    std::vector<Batch> batches;

    // Conservative buckets: a collision can add work, never hide a moved
    // endpoint. Keep masks outside the hot SIMD arrays for the dense path.
    std::vector<uint64_t> endpoints, mobile;
    uint64_t touched=0;

    void prepare_masks(size_t vertices) {
        auto mask=[vertices](const int *ids) {
            uint64_t bits=0;
            for (int k=0;k<4;++k) bits|=uint64_t(1) << (size_t(ids[k])*64/vertices);
            return bits;
        };
        endpoints.reserve(batches.size());
        mobile.reserve(groups.size());
        for (const auto &b:batches) endpoints.push_back(mask(b.a)|mask(b.b));
        for (const auto &g:groups) mobile.push_back(mask(g.ids));
    }

    // Each wave contains only independent edges. Finish the entire wave
    // before its dependants so adjacent batches seldom read fresh stores.
    // Each vertex still sees the original Gauss-Seidel correction order.
    void schedule(const Surface &c) {
        std::vector<size_t> next(c.targets.size());
        std::vector<std::vector<size_t>> waves;
        for (size_t j=0;j<c.edges.size();++j) {
            const auto &e=c.edges[j];
            size_t k=std::max(next[e.a],next[e.b]);
            if (k==waves.size()) waves.emplace_back();
            waves[k].push_back(j);
            next[e.a]=next[e.b]=k+1;
        }
        size_t count=0;
        for (const auto &wave:waves) count+=(wave.size()+3)/4;
        batches.resize(count);
        size_t j=0;
        for (const auto &wave:waves) {
            for (size_t i=0;i<wave.size();i+=4) {
                auto &batch=batches[j++];
                float shares[4];
                // Repeat a valid lane for short batches. The duplicate stores
                // are identical because all loads precede the scatter.
                for (int k=0;k<4;++k) {
                    const auto &e=c.edges[wave[i+k<wave.size() ? i+k : i]];
                    batch.a[k]=e.a;
                    batch.b[k]=e.b;
                    shares[k]=e.share;
                }
                batch.share=btClothSimd::MakeVectorRegister(shares[0],shares[1],shares[2],shares[3]);
            }
        }
    }

    void load_frame(const Surface &c) {
        const auto &p=c.sim.current;
        size_t i=0;
#if defined(__SSE2__) || defined(_M_X64)
        // One unaligned load per XYZ triplet. Its unused fourth lane reads
        // the next vertex's X, so handle the final vertex separately.
        const auto *src=reinterpret_cast<const unsigned char *>(p.data());
        const auto *ref=reinterpret_cast<const unsigned char *>(c.targets.data());
        for (;i+1<p.size();++i) {
            __m128 x,t;
            std::memcpy(&x,src+i*sizeof(Vec),sizeof(x));
            std::memcpy(&t,ref+i*sizeof(Vec),sizeof(t));
            _mm_store_ps(targets[i].v,t);
            _mm_store_ps(delta[i].v,_mm_sub_ps(x,t));
        }
#endif
        for (;i<p.size();++i) {
            Vec t=c.targets[i],d=p[i]-t;
            targets[i]={{t.x,t.y,t.z,0}};
            delta[i]={{d.x,d.y,d.z,0}};
        }
    }

    void spans(const Surface &c) {
        using namespace btClothSimd;
        const auto *x=targets.data();
        const V4 scale=VectorSetFloat1(1+c.slack), pad=VectorSetFloat1(.05f);
        for (auto &e:batches) {
            e.span=gather(e.b,x)-gather(e.a,x);
            e.rest=VectorSqrt(btCloth::Dot(e.span,e.span));
            e.limit=e.rest*scale+pad;
            e.limit_sq=e.limit*e.limit;
        }
    }

    template<bool Track, bool Selective=false>
    bool stretch_pass(Offset *offsets) {
        using namespace btClothSimd;
        const V4 one=VectorSetFloat1(1);
        bool changed=false;
        for (const auto &e:batches) {
            // Propagate immediately to later neighbours in this pass. An
            // earlier neighbour remains marked for the following pass.
            if constexpr (Selective)
                if (!(touched & endpoints[&e-batches.data()])) continue;
            XYZ a=gather(e.a,offsets), b=gather(e.b,offsets);
            XYZ d=e.span+b-a;
            V4 sq=btCloth::Dot(d,d);
            V4 active=VectorCompareGT(sq,e.limit_sq);
            if (!VectorMaskBits(active)) continue;
            XYZ fix=d*(one-e.limit/VectorSqrt(VectorSelect(active,sq,one)));
            XYZ u=a+fix*e.share, v=b-fix*(one-e.share);
            for (int k=0;k<3;++k) {
                u[k]=VectorSelect(active,u[k],a[k]);
                v[k]=VectorSelect(active,v[k],b[k]);
            }
            scatter(e.a,offsets,u);
            scatter(e.b,offsets,v);
            if constexpr (Track) touched|=endpoints[&e-batches.data()];
            changed=true;
        }
        return changed;
    }

    float strain_limit(const Offset *offsets,float slack) const {
        using namespace btClothSimd;
        const V4 one=VectorSetFloat1(1), scale=VectorSetFloat1(slack), pad=VectorSetFloat1(.25f);
        V4 best=one;
        for (const auto &e:batches) {
            XYZ d=e.span+gather(e.b,offsets)-gather(e.a,offsets);
            V4 sq=btCloth::Dot(d,d);
            V4 active=VectorCompareGT(sq,e.limit_sq);
            if (!VectorMaskBits(active)) continue;
            V4 denom=VectorSelect(active,VectorSqrt(sq)-e.rest,one);
            best=VectorMin(best,VectorSelect(active,(scale*e.rest+pad)/denom,one));
        }
        float lanes[4];
        VectorStore(best,lanes);
        return *std::min_element(lanes,lanes+4);
    }

    struct Collider {
        Vec axis;
        float sq,taper,inv;
        bool degenerate;
        XYZ a,b,dir,low,high;
        explicit Collider(const Capsule &s) {
            using namespace btClothSimd;
            axis=s.b-s.a;
            sq=dot(axis,axis);
            float dr=s.rb-s.ra;
            degenerate=sq<=dr*dr+1.e-8f;
            taper=degenerate ? 0.f : dr/std::sqrt(sq*(sq-dr*dr));
            inv=sq>1.e-8f ? 1/sq : 0.f;
            const btCloth::FContactBounds bounds(s.a,s.b,std::max(s.ra,s.rb));
            float lo[4],hi[4];
            VectorStore(bounds.Min,lo);
            VectorStore(bounds.Max,hi);
            a=XYZ::Broadcast(s.a); b=XYZ::Broadcast(s.b); dir=XYZ::Broadcast(axis);
            low=XYZ::Broadcast(lo); high=XYZ::Broadcast(hi);
        }
    };
    std::vector<Collider> colliders;

    void contacts(const Surface &c, const std::vector<Capsule> &shapes) {
        using namespace btClothSimd;
        colliders.clear();
        for (const auto &s:shapes) colliders.emplace_back(s);
        planes.clear();
        const V4 zero=VectorSetFloat1(0),radius=VectorSetFloat1(c.radius);
        // A vertex touches its planes in collider order. Keep all of them
        // together so each pass loads its offsets only once.
        for (auto &g:groups) {
            XYZ x=gather(g.ids,targets.data());
            for (size_t i=0;i<shapes.size();++i) {
                const auto &s=shapes[i];
                const auto &q=colliders[i];
                V4 outside=VectorMax(q.low[0]-x[0],x[0]-q.high[0]);
                for (int k=1;k<3;++k)
                    outside=VectorMax(outside,VectorMax(q.low[k]-x[k],x[k]-q.high[k]));
                if (VectorMaskBits(VectorCompareGT(outside,g.reach))==15) continue;
                XYZ hit,normal;
                V4 gap;
                if (!btCloth::CapsuleContactPrecomputed(q.a,q.b,q.dir,q.inv,s.ra,s.rb,q.sq,q.taper,
                        q.degenerate,x,zero,hit,normal,gap)) {
                    // Preserve the reference normal on the capsule centerline.
                    Vec normals[4],point;
                    float d[4];
                    for (int k=0;k<4;++k)
                        btCloth::CapsuleContactPrecomputed(s.a,s.b,q.axis,q.inv,s.ra,s.rb,q.sq,q.taper,
                            q.degenerate,c.targets[g.ids[k]],0.f,point,normals[k],d[k]);
                    const int ids[]={0,1,2,3};
                    normal=XYZ::Gather(ids,normals);
                    gap=MakeVectorRegister(d[0],d[1],d[2],d[3]);
                }
                V4 skip=VectorCompareGT(VectorMax(outside,gap),g.reach);
                if (VectorMaskBits(skip)==15) continue;
                // Inactive lanes must never trigger a correction or trim.
                V4 room=VectorSelect(skip,VectorSetFloat1(FLT_MAX),VectorMax(zero,gap));
                V4 bound=VectorSelect(skip,VectorSetFloat1(-FLT_MAX),VectorMin(zero,radius-gap));
                planes.push_back({normal,bound,room});
            }
            g.end=planes.size();
        }
    }

    // Project against each body plane and the travel sphere on each pass.
    // The final trim only shortens offsets that cross a plane.
    template<bool Trim, bool Track=false>
    bool constrain() {
        using namespace btClothSimd;
        const V4 one=VectorSetFloat1(1), zero=VectorSetFloat1(0);
        bool changed=false;
        size_t j=0;
        for (const auto &g:groups) {
            XYZ x=gather(g.ids,delta.data());
            bool dirty=false;
            for (;j<g.end;++j) {
                const auto &pl=planes[j];
                V4 d=btCloth::Dot(x,pl.normal);
                if constexpr (Trim) {
                    V4 approach=zero-d;
                    V4 active=VectorCompareGT(approach,pl.room+VectorSetFloat1(1.e-8f));
                    if (!VectorMaskBits(active)) continue;
                    V4 factor=VectorSelect(active,pl.room/VectorSelect(active,approach,one),one);
                    x=x*factor;
                } else {
                    V4 depth=pl.bound-d;
                    V4 active=VectorCompareGT(depth,zero);
                    if (!VectorMaskBits(active)) continue;
                    XYZ y=x+pl.normal*depth;
                    for (int k=0;k<3;++k) x[k]=VectorSelect(active,y[k],x[k]);
                }
                dirty=true;
            }
            if constexpr (!Trim) {
                V4 sq=btCloth::Dot(x,x);
                V4 active=VectorCompareGT(sq,g.travel_sq);
                if (VectorMaskBits(active)) {
                    x=x*VectorSelect(active,g.travel/VectorSqrt(VectorSelect(active,sq,one)),one);
                    dirty=true;
                }
            }
            if (dirty) {
                scatter(g.ids,delta.data(),x);
                if constexpr (Track) touched|=mobile[&g-groups.data()];
                changed=true;
            }
        }
        return changed;
    }

    void finish(Surface &c,float blend) const {
        using namespace btClothSimd;
        auto &p=c.sim.current;
        auto &prev=c.sim.previous;
        const V4 scale=VectorSetFloat1(blend), eps=VectorSetFloat1(1.e-8f);
        const V4 one=VectorSetFloat1(1),zero=VectorSetFloat1(0);
        size_t i=0;
        for (;i+4<=p.size();i+=4) {
            const int ids[]={int(i),int(i+1),int(i+2),int(i+3)};
            XYZ x=XYZ::Gather(ids,p.data());
            XYZ result=gather(ids,targets.data())+gather(ids,delta.data())*scale;
            XYZ diff=x-result, v=x-XYZ::Gather(ids,prev.data());
            V4 sq=btCloth::Dot(diff,diff), dv=btCloth::Dot(v,diff);
            V4 active=VectorSelect(VectorCompareGT(eps,sq),zero,VectorCompareGT(dv,zero));
            if (VectorMaskBits(active)) {
                XYZ corrected=v-diff*(dv/VectorSelect(active,sq,one));
                for (int k=0;k<3;++k) v[k]=VectorSelect(active,corrected[k],v[k]);
            }
            (result-v).Scatter(ids,prev.data(),15);
            result.Scatter(ids,p.data(),15);
        }
        for (;i<p.size();++i) {
            Vec result=c.targets[i]+Vec{delta[i][0],delta[i][1],delta[i][2]}*blend;
            Vec diff=p[i]-result, v=p[i]-prev[i];
            float sq=dot(diff,diff), dv=dot(v,diff);
            if (sq>=1.e-8f && dv>0) v-=diff*(dv/sq);
            prev[i]=result-v;
            p[i]=result;
        }
    }

public:
    void prepare(const Surface &c, bool sparse_stretch=false) {
        std::vector<int> ids;
        for (int i=0;i<int(c.sim.inv_mass.size());++i)
            if (c.sim.inv_mass[i]) ids.push_back(i);
        groups.resize((ids.size()+3)/4);
        for (size_t j=0;j<groups.size();++j) {
            auto &g=groups[j];
            for (int k=0;k<4;++k) g.ids[k]=ids[std::min(4*j+k,ids.size()-1)];
            g.travel=btClothSimd::VectorGather4(g.ids,[&](int i){
                const bool unmasked = !c.reference_pose_mask.empty() && i < int(c.reference_pose_mask.size()) && c.reference_pose_mask[i] <= 0.f;
                return unmasked ? 1.e6f : c.travel[i];
            });
            g.travel_sq=g.travel*g.travel;
            g.reach=btClothSimd::VectorGather4(g.ids,[&](int i){
                const bool unmasked = !c.reference_pose_mask.empty() && i < int(c.reference_pose_mask.size()) && c.reference_pose_mask[i] <= 0.f;
                return (unmasked ? std::max(c.travel[i], 200.f) : c.travel[i]) + c.radius;
            });
        }
        delta.resize(c.targets.size());
        targets.resize(c.targets.size());
        schedule(c);
        endpoints.clear();
        mobile.clear();
        if (sparse_stretch && batches.size()>=64) prepare_masks(c.targets.size());
    }

    void project(Surface &c,const std::vector<Capsule> &shapes,bool stretch) {
        load_frame(c);
        contacts(c,shapes);
        if (stretch) spans(c);
        bool settled=false;
        bool track=stretch && !endpoints.empty();
        touched=0;
        for (int pass=0;pass<4;++pass) {
            bool changed;
            if (track) {
                changed=pass==0 ? stretch_pass<true>(delta.data()) : stretch_pass<true,true>(delta.data());
                changed=constrain<false,true>() || changed;
                // Dense activity makes the mask branch more expensive than
                // the full sweep. Once dense, stay dense until the next frame.
                if (touched==UINT64_MAX) track=false;
            } else {
                changed=stretch && stretch_pass<false>(delta.data());
                changed=constrain<false>() || changed;
            }
            if (!changed) { settled=true; break; }
        }
        if (constrain<true>()) settled=false;
        // Only a settled iteration followed by no trim proves the strain
        // limit still holds at every endpoint.
        float blend=stretch && !settled ? strain_limit(delta.data(),c.slack) : 1.f;
        finish(c,blend);
    }
};
} // namespace ez
