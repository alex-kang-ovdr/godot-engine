#include "../free_sheet.hpp"
#include "../packed_substeps.hpp"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>

using namespace ez;

static void check(Vec ref, Vec got, const char *field, int width, int count,
                  int frame, int step, int index) {
    for (int k=0;k<3;++k) {
        if (std::isfinite(ref[k]) && std::memcmp(&ref[k],&got[k],sizeof(float))==0) continue;
        std::fprintf(stderr,"width=%d vertices=%d frame=%d step=%d vertex=%d %s[%d] ref=%a got=%a\n",
                     width,count,frame,step,index,field,k,ref[k],got[k]);
        std::exit(1);
    }
}

static int exercise(PackedSubsteps &plan, int width, int cols, int rows, int variant) {
    Surface sheet;
    Solver &ref=sheet.sim;
    std::vector<int32_t> tri;
    sheet.slack=variant%2 ? 0.f : .04f;
    for (int y=0;y<rows;++y) for (int x=0;x<cols;++x) {
        int i=y*cols+x;
        bool pin=variant!=1 && (!y || (variant>=3 && i%7==2 && i!=cols));
        ref.current.push_back({2.f*x, -2.f*y, 0.f});
        ref.inv_mass.push_back(pin ? 0.f : 1.f/(variant==4 ? 12.f+i%7 : 15.f));
        if (x+1<cols && y+1<rows)
            tri.insert(tri.end(),{i,i+1,i+cols,i+cols,i+1,i+cols+1});
    }
    // Include empty spring plans, isolated tethers, and meshes without anchors.
    if (!sheet.topology(tri.data(),int(tri.size()),variant>=5 ? 0.f : .98f,
                        variant==2 || variant==6 ? 0.f : .78f,variant>=5 ? 0.f : .22f)
        || !pack_fold_links(ref,.22f)) std::abort();
    std::vector<Link> tethers;
    tethers.swap(ref.stretch);
    ref.prepare(.5f,.2f);
    const auto rest=ref.current;
    Solver got=ref;
    plan.prepare(got,tethers,width);
    const int count=cols*rows;
    int total=0;
    for (int frame=0;frame<24;++frame) {
        for (int i=0;i<count;++i) {
            Vec p=ref.current[i], v=(p-ref.previous[i])*.65f;
            if (!ref.inv_mass[i]) {
                p=rest[i]+Vec{.125f*(frame%5),0.f,.0625f*((i+frame)%3)};
                v={};
            } else {
                p+=(rest[i]-p)*.125f;
                if (!frame) p.y+=i%2 ? .5f : -1.f;
            }
            ref.current[i]=got.current[i]=p;
            ref.previous[i]=got.previous[i]=p-v;
        }
        const int steps[]={1,3,8,16};
        int n=steps[frame%4];
        float dt=1.f/(60*n);
        for (int k=0;k<n;++k) {
            Vec gravity{13.f,-981.f,5.f};
            Vec center=ref.current[cols], axis{0,0,2}, velocity{5,-1,3};
            std::vector<Capsule> shapes;
            if (frame%6==1) shapes.push_back({center,center,1,1,velocity});
            if (frame%6==2) shapes.push_back({center-axis,center+axis,1,1,velocity});
            if (frame%6==4) {
                shapes.push_back({{1,-4,0},{float(cols),-5,.1f},2.f,2.f,velocity});
                shapes.push_back({{5,-7,1},{5,-7,1},3,3,{}});
            }
            if (frame%6==5)
                shapes.push_back({{2,-4,1},{float(cols),-6,.5f},2.f,1.f,velocity});
            if (frame%6==3) {
                shapes.push_back({{1,-4,0},{float(cols),-5,.1f},.5f,2.f,velocity});
                shapes.push_back({{8,-10,1},{8,-10,1},2,2,{}});
                shapes.push_back({{500,0,0},{500,2,0},1,2,{}});
            }
            // Exercise multi-contact packets, including a change back to
            // the general path when the list exceeds the short-list limit.
            if (frame>=12 && frame%6==4) {
                shapes.push_back({{2,-5,0},{6,-5,1},2,2,velocity});
                shapes.push_back({{5,-6,0},{8,-9,0},2,2,{}});
                shapes.push_back({{2,-6,2},{5,-7,2},1,1,velocity});
                if (k%2) shapes.push_back({{1,-8,0},{6,-9,0},1,1,{}});
            }
            ref.step(dt,gravity,0,shapes,1,width,n,k);
            project_tethers(ref,tethers);
            plan.step(got,dt,gravity,shapes,n,k);
            for (int i=0;i<count;++i) {
                check(ref.current[i],got.current[i],"current",width,count,frame,k,i);
                check(ref.previous[i],got.previous[i],"previous",width,count,frame,k,i);
            }
            ++total;
        }
    }
    return total;
}

int main() {
    PackedSubsteps plan;
    int runs=0, total=0;
    for (int width : {8,4,1}) {
        // Reuse the same plan across sizes to catch stale batches and tails.
        const int grids[][3]={{29,33,3},{2,2,0},{3,3,1},{4,3,2},{5,6,4},
                              {17,16,0},{9,4,5},{4,4,6},{3,2,3}};
        for (const auto &g : grids) {
            total+=exercise(plan,width,g[0],g[1],g[2]);
            ++runs;
        }
    }
    std::printf("PASS packed substeps: %d cases, %d substeps, bitwise positions/history\n",runs,total);
}
