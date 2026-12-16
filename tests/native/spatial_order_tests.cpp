#include "../../source/native/MayaQuadDrawNativeBridgeV16/SpatialOrder.h"
#include <cstdio>
#include <cstdlib>
#include <random>
#include <limits>
using namespace mqd_spatial;
void expect(bool value) { if (!value) std::abort(); }
static void verify(const std::vector<Key>& data, int a,int b,int depth=0) {
    expect(depth<64);
    if (b-a<=8) return;
    int mid=split(data,a,b);
    expect(mid>a && mid<b);
    if (data[a].code!=data[b-1].code) expect(data[mid-1].code<data[mid].code);
    verify(data,a,mid,depth+1);
    verify(data,mid,b,depth+1);
}
int main() {
    std::mt19937 rng(100);
    int cases=0;
    expect(encode(0,0,0)==0 && encode(1,1,1)==7 && encode(1023,1023,1023)==0x3fffffff);
    expect(encode(-2,0,0)==0 && encode(std::numeric_limits<float>::quiet_NaN(),0,0)==0);
    for (int count : {0,1,7,8,9,30,300,3721,51200}) for (int shape=0;shape<4;++shape) {
        std::vector<Key> data;
        for(int i=0;i<count;++i) {
            const float x=float(rng()%1024), y=float(rng()%1024), z=float(rng()%1024);
            data.push_back({encode(shape>0?x:0,shape>1?y:0,shape>2?z:0),i});
        }
        auto reference=data;
        order(data);
        std::stable_sort(reference.begin(),reference.end(),[](auto a,auto b){return a.code<b.code;});
        for(int i=0;i<count;++i) expect(data[i].code==reference[i].code && data[i].index==reference[i].index);
        verify(data,0,count);
        ++cases;
    }
    std::printf("Spatial index %d distributions + 2 boundary checks passed\n",cases);
}
