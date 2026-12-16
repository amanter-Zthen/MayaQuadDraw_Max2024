#include "../../source/native/MayaQuadDrawInternalRelaxV21/RelaxPath.h"
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <vector>

namespace {
using namespace mqd_relax;
int checks = 0;
void check(bool condition, const char* msg) {
    if (!condition) { std::fprintf(stderr,"FAIL %s\n",msg); std::exit(1); }
    ++checks;
}
std::vector<double> threePasses(int steps) {
    Path path;
    std::vector<double> samples;
    auto dab = [&](double x, double, double) { samples.push_back(x); };
    path.feed(248,147,36,dab);
    for (int turn = 0; turn < 3; ++turn) {
        for (int j = 1; j <= steps; ++j) {
            const double d = 144.0 * j / steps;
            path.feed(turn == 1 ? 392-d : 248+d,147,36,dab);
        }
    }
    return samples;
}
}

int main() {
    const auto fast = threePasses(1);
    check(fast.size()==76, "fixed spacing with endpoint exactly on a step");
    for (int steps : { 2, 12, 72, 101, 512 }) {
        const auto dense = threePasses(steps);
        check(fast.size()==dense.size(),"message rate does not change dab count");
        bool same=true;
        for (size_t i=0; i<fast.size(); ++i) same &= std::abs(fast[i]-dense[i])<1.e-7;
        check(same,"message rate does not change sample positions");
    }
    Path path;
    int dabs=0;
    double lastX=0, lastY=0;
    auto sample=[&](double x, double y, double) { ++dabs; lastX=x; lastY=y; };
    path.feed(std::numeric_limits<double>::quiet_NaN(),1,25,sample);
    path.feed(2,2,0,sample);
    check(dabs==0,"reject invalid inputs");
    path.feed(0,0,25,sample);
    for(int i=0; i<200; ++i) path.feed(0,0,25,sample);
    check(dabs==1,"resting over a vertex does not accumulate");
    path.feed(3,0,25,sample);
    path.feed(3,3,25,sample);
    check(dabs==2 && lastX==3 && lastY==1,"carry distance around a corner, do not cut across it");
    path={};
    path.feed(250,250,25,sample);
    check(dabs==3 && lastX==250 && lastY==250,"pen-up does not bridge gaps");
    check(weight(0.5f,0.5f)==1 && weight(0.95f,0.5f)<0.05f,"soft rim");
    check(weight(1,1)==0 && weight(0.99f,1)==1,"hard rim");
    check(blend(1,0,1)==0 && blend(0,1,1)==0,"no strength or influence");
    check(blend(1,1,1)<=0.44f && blend(1,1,0.16f)>blend(1,0.25f,0.16f),"bounded gain");
    std::printf("Continuous Relax path checks=%d failures=0\n",checks);
    return 0;
}
