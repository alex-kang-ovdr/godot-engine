#include <cassert>
#include <chrono>
#include <cmath>
#include <iostream>
#include <vector>
extern "C" int intersections(int,const float*,int,const int*,int*,float*,int);
static void check(const char* n, std::vector<float> xyz,std::vector<int> tri,int expect,float sign=0){
 int ids[32]{};float lens[16]{};int got=intersections((int)xyz.size()/3,xyz.data(),(int)tri.size()/3,tri.data(),ids,lens,16);
 std::cout<<n<<" pairs="<<got;if(got)std::cout<<" measure="<<lens[0];std::cout<<"\n";
 assert(got==expect);if(sign<0)assert(got&&lens[0]<0);if(sign>0)assert(got&&lens[0]>0);
}
int main(){
 check("transverse",{ -1,-1,0, 1,-1,0, 0,1,0, 0,-.5f,-1, 0,-.5f,1, 0,.8f,0 },{0,1,2,3,4,5},1,1);
 check("coplanar overlap",{0,0,0,2,0,0,0,2,0, .5f,.5f,0,1.5f,.5f,0,.5f,1.5f,0},{0,1,2,3,4,5},1,-1);
 check("coplanar edge touch",{0,0,0,1,0,0,0,1,0,1,0,0,1,1,0,0,1,0},{0,1,2,3,4,5},0);
 check("shared index",{0,0,0,1,0,0,0,1,0,0,0,0,0,0,1,1,0,0},{0,1,2,0,4,5},0);
 check("mm scale",{0,0,0,.001f,0,0,0,.001f,0,.0005f,.0002f,-.001f,.0005f,.0002f,.001f,.0005f,.0008f,0},{0,1,2,3,4,5},1,1);
 std::vector<float> xyz;std::vector<int> tri;
 for(int k=0;k<2;k++){float x=float(k*10);int b=(int)xyz.size()/3;xyz.insert(xyz.end(),{x-1,-1,0,x+1,-1,0,x,1,0,x,-.5f,-1,x,-.5f,1,x,.8f,0});tri.insert(tri.end(),{b,b+1,b+2,b+3,b+4,b+5});}
 int ids[2]{};float len[1]{};int n=intersections(12,xyz.data(),4,tri.data(),ids,len,1);std::cout<<"capacity total="<<n<<" first="<<ids[0]<<","<<ids[1]<<"\n";assert(n==2);
 xyz.clear();tri.clear();const int count=30000;
 for(int i=0;i<count;i++){float x=float(i)*.01f;int b=(int)xyz.size()/3;xyz.insert(xyz.end(),{x,0,0,x+.002f,0,0,x,.002f,0});tri.insert(tri.end(),{b,b+1,b+2});}
 auto t=std::chrono::steady_clock::now();n=intersections(count*3,xyz.data(),count,tri.data(),nullptr,nullptr,0);auto ms=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-t).count();std::cout<<"sparse "<<count<<" triangles pairs="<<n<<" ms="<<ms<<"\n";assert(n==0);
}
