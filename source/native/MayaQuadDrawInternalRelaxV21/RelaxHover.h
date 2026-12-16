#pragma once
// Conservative fast path for Shift hover. Take only an unambiguous interior
// hit. Every loose/border/uncertain hit keeps the full original preview path.
namespace {
struct BrushHit {
    int kind = 0, id = -1;
};

struct HoverPoint {
    Point3 world;
    Point2 p;
    int visible = -1;
};

BrushHit interiorBrushHit(INode* owner, INode* target, float x, float y,
                          float threshold, float offset) {
    auto* ep = EPolyFromNode(owner);
    auto* mesh = ep ? ep->GetMeshPtr() : nullptr;
    auto& vp = GetCOREInterface()->GetActiveViewExp();
    if (!mesh || !vp.IsAlive() || !vp.getGW() || !mesh->GetFlag(MN_MESH_FILLED_IN) ||
        !mesh->GetVEdge() || owner == target || !BuildTargetTriangleCache(target)) return {};
    const Matrix3 tm = owner->GetObjectTM(GetCOREInterface()->GetTime());
    auto& gw = *vp.getGW();
    const float scale = ScriptToViewportPixelScale(vp);
    const float tolerance = std::max(0.01f,std::abs(offset)*1.5f);
    static std::vector<HoverPoint> pts;
    pts.resize(mesh->numv);
    const Matrix3 old=gw.getTransform();
    gw.setTransform(Matrix3());
    for(int i=0; i<mesh->numv; ++i) {
        auto& pt=pts[i];
        pt.visible=0;
        pt.p=Point2(0.f,0.f);
        if(mesh->v[i].GetFlag(MN_DEAD)) continue;
        pt.world=mesh->v[i].p*tm;
        IPoint3 s;
        gw.wTransPoint(&pt.world,&s);
        pt.p=Point2(s.x/scale,s.y/scale);
        if(s.x>=0 && s.x<gw.getWinSizeX() && s.y>=0 && s.y<gw.getWinSizeY()) pt.visible=-1;
    }
    gw.setTransform(old);
    auto visible = [&](int id) {
        auto& p=pts[id];
        if(p.visible<0) p.visible=CandidateBelongsToVisibleSurfaceLayer(p.world,vp,gw,tolerance,true) ? 1 : 0;
        return p.visible==1;
    };

    const Point2 cursor(x,y);
    auto sq = [](const Point2& p){return p.x*p.x+p.y*p.y;};
    float best = threshold*threshold;
    int id = -1;
    for(int i=0; i<mesh->numv; ++i) {
        if (pts[i].visible==0) continue;
        const float d=sq(cursor-pts[i].p);
        if (d > (threshold+2)*(threshold+2) || !visible(i)) continue;
        if (mesh->GetVEdge()[i].Count()==0 || IsBoundaryVertex(*mesh,i) ||
            mesh->v[i].GetFlag(MN_HIDDEN)) return {};
        if(d<=best && (id<0 || d<best)) { id=i; best=d; }
    }
    if(id>=0) return {1,id};
    threshold=std::max(5.f,threshold*0.65f);
    best=threshold*threshold;
    for(int i=0; i<mesh->nume; ++i) {
        const auto& e=mesh->e[i];
        if(e.GetFlag(MN_DEAD) || e.v1<0 || e.v2<0 || e.v1>=mesh->numv || e.v2>=mesh->numv) continue;
        if(!pts[e.v1].visible || !pts[e.v2].visible) continue;
        const auto& a=pts[e.v1].p;
        const Point2 u=pts[e.v2].p-a;
        const Point2 v=cursor-a;
        const float t=std::clamp((u.x*v.x+u.y*v.y)/std::max(sq(u),1.e-8f),0.f,1.f);
        const float d=sq(v-u*t);
        if(d>(threshold+2)*(threshold+2) || !visible(e.v1) || !visible(e.v2)) continue;
        if(e.f1<0 || e.f2<0 || e.GetFlag(MN_HIDDEN)) return {};
        if(d<=best && (id<0 || d<best)) {id=i;best=d;}
    }

    if(id>=0) return {2,id};
    for(int i=0; i<mesh->numf; ++i) {
        const auto& f=mesh->f[i];
        if(f.GetFlag(MN_DEAD|MN_HIDDEN) || f.deg<3) continue;
        bool inside=false;
        for(int j=0, k=f.deg-1; j<f.deg; k=j++) {
            const auto& a=pts[f.vtx[k]].p;
            const auto& b=pts[f.vtx[j]].p;
            if((a.y>y)!=(b.y>y) && x<(b.x-a.x)*(y-a.y)/(b.y-a.y)+a.x)
                inside=!inside;
        }
        if(!inside) continue;
        for(int j=0; j<f.deg; ++j) if(!visible(f.vtx[j])) return {};
        return {3,i};
    }
    return {};
}
}

def_visible_primitive(MQDRelaxHover, "MQDRelaxHover");
Value* MQDRelaxHover_cf(Value** args, int count) {
    check_arg_count(MQDRelaxHover,6,count);
    const auto hit=interiorBrushHit(args[0]->to_node(),args[1]->to_node(),args[2]->to_float(),
        args[3]->to_float(),args[4]->to_float(),args[5]->to_float());
    if(!hit.kind) return &undefined;
    return new Point2Value(Point2(float(hit.kind),float(hit.id+1)));
}
