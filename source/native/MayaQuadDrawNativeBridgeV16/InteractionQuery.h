#pragma once
// Included by V16 after the target-surface and Step Build helpers.
// Scratch belongs to a single Max main-thread query. Never carry picks, mesh
// pointers, or component IDs across mouse events, stack changes, or Undo.
namespace mqd_query {

struct Sample {
    Point3 world;
    Point2 pixel;
    float depth = 0;
    int layer = -1;
    bool inside = false;
    bool live = false;
};

inline float sq(const Point2& p) { return p.x*p.x + p.y*p.y; }
inline float segment(const Point2& p, const Point2& a, const Point2& b) {
    const auto d = b - a;
    const auto v = p - a;
    if (sq(d)<1.e-6f) return sq(v);
    const float t = std::clamp((v.x*d.x + v.y*d.y)/sq(d),0.f,1.f);
    return sq(p-(a+d*t));
}
inline bool crossing(const Point2& p, const Point2& a, const Point2& b) {
    if ((a.y>p.y)==(b.y>p.y)) return false;
    const float dy = b.y-a.y;
    return p.x < (b.x-a.x)*(p.y-a.y)/(std::abs(dy)<1.e-6f?1.e-6f:dy)+a.x;
}
struct Projection {
    ViewExp& view;
    GraphicsWindow& gw;
    MNMesh& mesh;
    const float tolerance;
    std::vector<Sample> points;
    Projection(INode& owner, ViewExp& v, MNMesh& m, float offset)
        : view(v), gw(*v.getGW()), mesh(m),
          tolerance(std::max(kDefaultSurfaceEpsilon,std::abs(offset)*1.5f)), points(m.numv) {
        const auto tm=owner.GetObjectTM(GetCOREInterface()->GetTime());
        const auto old=gw.getTransform();
        gw.setTransform(Matrix3());
        // Match Max 2024 mxsagni/GraphicsWindow.cpp, including rounding of Z.
        const int w=MAXScript::GetValueUIUnscaled(float(gw.getWinSizeX()));
        const int h=MAXScript::GetValueUIUnscaled(float(gw.getWinSizeY()));
        for (int i=0; i<m.numv; ++i) {
            if (m.v[i].GetFlag(MN_DEAD)) continue;
            auto& s=points[i];
            s.world=m.v[i].p*tm;
            if (!std::isfinite(s.world.x)||!std::isfinite(s.world.y)||!std::isfinite(s.world.z)) continue;
            IPoint3 q(0,0,0);
            gw.wTransPoint(&s.world,&q);
            s.pixel.x=float(MAXScript::GetValueUIUnscaled(float(q.x)));
            s.pixel.y=float(MAXScript::GetValueUIUnscaled(float(q.y)));
            s.depth=float(MAXScript::GetValueUIUnscaled(float(q.z)));
            s.live=true;
            s.inside=s.pixel.x>=0 && s.pixel.y>=0 && s.pixel.x<w && s.pixel.y<h;
        }
        gw.setTransform(old);
    }
    bool usable(int i) const { return i>=0 && i<mesh.numv && points[i].inside; }
    bool visible(int i) {
        auto& v=points[i];
        if (v.layer<0) v.layer=CandidateBelongsToVisibleSurfaceLayer(v.world,view,gw,tolerance,true) ? 1 : 0;
        return v.layer==1;
    }
    // A weld includes clipped candidates just beyond the viewport, excludes
    // its moving source, and preserves the historical last-ID tie break.
    int nearest(const Point2& p, float& best, int exclude) {
        int winner=-1;
        for (int i=0; i<mesh.numv; ++i) {
            const auto& s=points[i];
            if (i==exclude || !(exclude<0?s.inside:s.live)) continue;
            const float d=sq(s.pixel-p);
            if (d>best || (exclude<0 && winner>=0 && d==best) || !visible(i)) continue;
            best=d;
            winner=i;
        }
        return winner;
    }
    int edge(const Point2& p, float threshold) {
        int winner=-1;
        float best=threshold*threshold;
        for (int i=0;i<mesh.nume;++i) {
            const auto& e=mesh.e[i];
            if (e.GetFlag(MN_DEAD) || !usable(e.v1) || !usable(e.v2)) continue;
            const auto& a=points[e.v1].pixel;
            const auto& b=points[e.v2].pixel;
            if (p.x<std::min(a.x,b.x)-threshold || p.x>std::max(a.x,b.x)+threshold ||
                p.y<std::min(a.y,b.y)-threshold || p.y>std::max(a.y,b.y)+threshold) continue;
            const float d=segment(p,a,b);
            if (d>best || (winner>=0 && d==best) || !visible(e.v1) || !visible(e.v2)) continue;
            winner=i;
            best=d;
        }
        return winner;
    }
    int face(const Point2& p) {
        int winner=-1;
        float best=1.e20f;
        for (int i=0;i<mesh.numf;++i) {
            const auto& f=mesh.f[i];
            if (f.GetFlag(MN_DEAD) || f.deg<3) continue;
            bool inside=false, ok=true;
            float z=0;
            for (int j=0,k=f.deg-1; j<f.deg; k=j++) {
                const int a=f.vtx[j], b=f.vtx[k];
                if (!usable(a)||!usable(b)) { ok=false; break; }
                if (crossing(p,points[a].pixel,points[b].pixel)) inside=!inside;
                z+=points[a].depth;
            }
            if (!ok || !inside || z/f.deg>=best) continue;
            for (int j=0; j<f.deg; ++j) if (!visible(f.vtx[j])) {ok=false;break;}
            if (ok) { winner=i; best=z/f.deg; }
        }
        return winner;
    }
};

inline MNMesh* forQuery(INode* owner, INode* target, ViewExp& view) {
    if (!owner || !target || owner==target || !view.IsAlive() || !view.getGW()) return nullptr;
    auto* ep=EPolyFromNode(owner);
    auto* mesh=ep?ep->GetMeshPtr():nullptr;
    return mesh && BuildTargetTriangleCache(target) ? mesh : nullptr;
}
}

// Result: #(kind, one-based component, world points). Weld instead returns
// #(one-based target, distance). A miss on components is resolved by the
// original SurfaceHitAt routine in the caller.
def_visible_primitive(MQDNativeV16Pick, "MQDNativeV16Pick");
Value* MQDNativeV16Pick_cf(Value** args, int count) {
    check_arg_count(MQDNativeV16Pick,7,count);
    auto* owner=args[0]->to_node();
    auto* target=args[1]->to_node();
    const Point2 p(args[2]->to_float(),args[3]->to_float());
    const float radius=args[4]->to_float(), offset=args[5]->to_float();
    const int skip=args[6]->to_int();
    auto& view=GetCOREInterface()->GetActiveViewExp();
    auto* mesh=mqd_query::forQuery(owner,target,view);
    if (!mesh || skip<0 || skip>mesh->numv || !std::isfinite(radius) || !std::isfinite(offset)) return &undefined;
    mqd_query::Projection data(*owner,view,*mesh,offset);
    float best=radius*radius+(skip?0.0001f:0.f);
    int id=data.nearest(p,best,skip-1), kind=id>=0?1:0;
    if (!skip && !kind) {
        id=data.edge(p,std::max(5.f,radius*0.65f));
        if (id>=0) {
            const auto& e=mesh->e[id];
            auto alive=[&](int i) {return i>=0 && i<mesh->numf && !mesh->f[i].GetFlag(MN_DEAD);};
            kind=(alive(e.f1)&&alive(e.f2))?3:2;
        } else {
            id=data.face(p);
            if (id>=0) kind=4;
        }
    }
    MAXScript_TLS* _tls=static_cast<MAXScript_TLS*>(TlsGetValue(thread_locals_index));
    one_typed_value_local_tls(Array* out);
    vl.out=new Array(3);
    if (skip) {
        vl.out->append(Integer::intern(id+1));
        vl.out->append(Float::intern(std::sqrt(best)));
    } else {
        vl.out->append(Integer::intern(kind));
        vl.out->append(Integer::intern(id+1));
        auto* pts=new Array(4);
        vl.out->append(pts);
        auto appendPoint=[&](int v){pts->append(new Point3Value(data.points[v].world));};
        if (kind==1) appendPoint(id);
        if (kind==2 || kind==3) {
            appendPoint(mesh->e[id].v1);
            appendPoint(mesh->e[id].v2);
        }
        if (kind==4) {
            auto& f=mesh->f[id];
            for (int j=0; j<f.deg; ++j) appendPoint(f.vtx[j]);
        }
    }
    return_value_tls(vl.out);
}

// All three domains are produced from the same projection and the same
// Step Build mask. The obstacle set deliberately includes rear-facing and
// hidden components. Only the shortlist uses the facing and hidden tests.
def_visible_primitive(MQDNativeV16PreviewData, "MQDNativeV16PreviewData");
Value* MQDNativeV16PreviewData_cf(Value** args, int count) {
    check_arg_count(MQDNativeV16PreviewData,3,count);
    auto* owner=args[0]->to_node();
    auto* target=args[1]->to_node();
    const float offset=args[2]->to_float();
    auto& view=GetCOREInterface()->GetActiveViewExp();
    auto* mesh=mqd_query::forQuery(owner,target,view);
    if (!mesh || !std::isfinite(offset)) return &undefined;
    mqd_query::Projection data(*owner,view,*mesh,offset);
    mqd_stepbuild::CandidateMask mask(mesh->numv);
    if (!BuildStepBuildCandidateMask(*mesh,*owner,mask)) return &undefined;
    MAXScript_TLS* _tls=static_cast<MAXScript_TLS*>(TlsGetValue(thread_locals_index));
    one_typed_value_local_tls(Array* result);
    vl.result=new Array(11);
    Array* fields[11];
    for (int k=0;k<11;++k) {
        fields[k]=new Array(k<3?mesh->numv:64);
        vl.result->append(fields[k]);
    }
    for (int i=0;i<mesh->numv;++i) {
        const auto& s=data.points[i];
        if (!s.inside || !data.visible(i)) continue;
        auto* id=Integer::intern(i+1);
        fields[0]->append(id);
        auto* world=new Point3Value(s.world);
        fields[1]->append(world);
        auto* pixel=new Point2Value(s.pixel);
        fields[2]->append(pixel);
        const bool hidden=mesh->v[i].GetFlag(MN_HIDDEN)!=0;
        if (mask.SourceEligible(i,false,hidden)) {
            fields[3]->append(id); fields[4]->append(pixel);
        }
        if (mask.Internal(i)) {
            fields[5]->append(id); fields[6]->append(world);
        } else if (mask.Eligible(i,false,hidden)) {
            fields[7]->append(id); fields[8]->append(world); fields[9]->append(pixel);
            fields[10]->append(mask.Loose(i)?Name::intern(_T("loose")):Name::intern(_T("boundary")));
        }
    }
    return_value_tls(vl.result);
}

// Reduce only the combinations to be tested, never change ranking. First
// select the same ten nearest sources (including loose dots). A triangle
// must have three real one-face sides; the script checks every survivor.
def_visible_primitive(MQDNativeV16HoleTriples, "MQDNativeV16HoleTriples");
Value* MQDNativeV16HoleTriples_cf(Value** args, int count) {
    check_arg_count(MQDNativeV16HoleTriples,6,count);
    auto* ep=EPolyFromNode(args[0]->to_node());
    auto* m=ep?ep->GetMeshPtr():nullptr;
    if (!m || !is_array(args[1]) || !is_array(args[2])) return &undefined;
    auto* ids=static_cast<Array*>(args[1]);
    auto* pixels=static_cast<Array*>(args[2]);
    const auto p=args[3]->to_point2();
    const float radius=args[4]->to_float();
    const int limit=args[5]->to_int();
    if (ids->size!=pixels->size || limit<3 || limit>32) return &undefined;
    std::vector<std::pair<float,int>> pool;
    for (int i=0;i<ids->size;++i) {
        const float d=mqd_query::sq(pixels->data[i]->to_point2()-p);
        if (d<=radius*radius) pool.emplace_back(d,i);
    }
    const int n=std::min(limit,int(pool.size()));
    std::vector<int> slot(m->numv,-1);
    for (int i=0;i<n;++i) {
        // Match the original selection-sort tie order; only the prefix matters.
        auto it=std::min_element(pool.begin()+i,pool.end(),[](auto a,auto b){ return a.first<b.first; });
        std::iter_swap(pool.begin()+i,it);
        const int v=ids->data[pool[i].second]->to_int()-1;
        if (v<0 || v>=m->numv) return &undefined;
        slot[v]=i;
    }
    bool adj[32][32]{};
    for (int e=0;e<m->nume;++e) {
        const auto& edge=m->e[e];
        if (edge.GetFlag(MN_DEAD) || edge.v1<0 || edge.v2<0 || edge.v1>=m->numv || edge.v2>=m->numv) continue;
        const int a=slot[edge.v1], b=slot[edge.v2];
        if (a<0 || b<0) continue;
        auto live=[&](int f){return f>=0 && f<m->numf && !m->f[f].GetFlag(MN_DEAD);};
        if (live(edge.f1)!=live(edge.f2)) adj[a][b]=adj[b][a]=true;
    }
    MAXScript_TLS* _tls=static_cast<MAXScript_TLS*>(TlsGetValue(thread_locals_index));
    one_typed_value_local_tls(Array* result);
    vl.result=new Array(4);
    for (int i=0;i<n;++i) for (int j=i+1;j<n;++j) if (adj[i][j])
        for (int k=j+1;k<n;++k) if (adj[i][k] && adj[j][k]) {
            auto* row=new Array(3);
            vl.result->append(row);
            for (int a : {i,j,k}) row->append(Integer::intern(pool[a].second+1));
        }
    return_value_tls(vl.result);
}

namespace mqd_query {
inline float orient(const Point2& a,const Point2& b,const Point2& c) {
    return (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x);
}
inline bool separated(float a,float b,float eps) {
    return (a>eps && b<-eps) || (b>eps && a<-eps);
}
inline bool intersects(const Point2& a,const Point2& b,const Point2& c,const Point2& d,float eps) {
    return separated(orient(a,b,c),orient(a,b,d),eps) && separated(orient(c,d,a),orient(c,d,b),eps);
}
}
// Local guards keep their original obstacle domains: visible vertices for
// coverage and screen clearance, ALL live edges for a possible crossing.
// The script supplies the exact local frame and edge-existence flags.
def_visible_primitive(MQDNativeV16CheckSides, "MQDNativeV16CheckSides");
Value* MQDNativeV16CheckSides_cf(Value** args, int count) {
    check_arg_count(MQDNativeV16CheckSides,9,count);
    auto* owner=args[0]->to_node();
    auto* ep=EPolyFromNode(owner);
    auto* mesh=ep?ep->GetMeshPtr():nullptr;
    if (!mesh) return &undefined;
    for (int j=1;j<=7;++j) if (!is_array(args[j])) return &undefined;
    auto arr=[&](int i){return static_cast<Array*>(args[i]);};
    auto *ids=arr(1), *corners=arr(2), *pixels=arr(3), *visible=arr(4), *visiblePx=arr(5),
         *frame=arr(6), *exists=arr(7);
    const float scale=args[8]->to_float();
    const int n=ids->size;
    if ((n!=3 && n!=4) || corners->size!=n || pixels->size!=n || visible->size!=visiblePx->size ||
        frame->size!=4 || exists->size!=n || !std::isfinite(scale)) return &undefined;
    const Point3 o=frame->data[0]->to_point3(), u=frame->data[1]->to_point3(),
                 v=frame->data[2]->to_point3(), normal=frame->data[3]->to_point3();
    const auto tm=owner->GetObjectTM(GetCOREInterface()->GetTime());
    const float plane=std::max(0.0001f,scale*0.035f), crossEps=std::max(0.000001f,scale*scale*0.00001f);
    auto local=[&](const Point3& q){return Point2(DotProd(q-o,u),DotProd(q-o,v));};
    auto onPlane=[&](const Point3& q){return std::abs(DotProd(q-o,normal))<=plane;};
    int id[4]; Point2 screen[4], poly[4];
    for (int j=0;j<n;++j) {
        id[j]=ids->data[j]->to_int()-1;
        if (id[j]<0 || id[j]>=mesh->numv) return &undefined;
        screen[j]=pixels->data[j]->to_point2();
        poly[j]=local(corners->data[j]->to_point3());
    }
    bool through=false;
    for (int i=0;i<visible->size;++i) {
        const int k=visible->data[i]->to_int()-1;
        if (k<0 || k>=mesh->numv || mesh->v[k].GetFlag(MN_DEAD)) return &undefined;
        if (std::find(id,id+n,k)!=id+n) continue;
        const auto q=mesh->v[k].p*tm;
        if (onPlane(q)) {
            const Point2 t=local(q);
            bool inside=false;
            for (int j=0,b=n-1; j<n; b=j++) if (mqd_query::crossing(t,poly[j],poly[b])) inside=!inside;
            if (inside) return Integer::intern(1);
        }
        const auto px=visiblePx->data[i]->to_point2();
        for (int j=0; j<n && !through; ++j)
            through=mqd_query::segment(px,screen[j],screen[(j+1)%n])<25.f;
    }
    for (int j=0;j<n;++j) {
        if (exists->data[j]==&true_value) continue;
        const int b=(j+1)%n;
        for (int k=0;k<mesh->nume;++k) {
            const auto& e=mesh->e[k];
            if (e.GetFlag(MN_DEAD) || e.v1==id[j] || e.v2==id[j] || e.v1==id[b] || e.v2==id[b]) continue;
            if (e.v1<0 || e.v2<0 || e.v1>=mesh->numv || e.v2>=mesh->numv) return &undefined;
            const auto a=mesh->v[e.v1].p*tm, d=mesh->v[e.v2].p*tm;
            if (onPlane(a) && onPlane(d) && mqd_query::intersects(poly[j],poly[b],local(a),local(d),crossEps))
                return Integer::intern(2);
        }
    }
    return Integer::intern(through?3:0);
}

// A closed hole has stronger evidence than screen-space proximity. Require
// degree two on the entire open boundary (including off-screen vertices),
// a unique four-edge cycle under the blank cursor and four visible corners.
// An exterior rim would use the same projected winding as its old faces;
// only the opposite, forward-facing continuation can be prepared by V16.
def_visible_primitive(MQDNativeV16QuadHole, "MQDNativeV16QuadHole");
Value* MQDNativeV16QuadHole_cf(Value** args,int count) {
    check_arg_count(MQDNativeV16QuadHole,4,count);
    auto* ep=EPolyFromNode(args[0]->to_node());
    auto* m=ep?ep->GetMeshPtr():nullptr;
    if (!m || !is_array(args[1]) || !is_array(args[2])) return &undefined;
    auto* ids=static_cast<Array*>(args[1]);
    auto* pixels=static_cast<Array*>(args[2]);
    if (ids->size!=pixels->size || ids->size<4) return &undefined;
    const Point2 p=args[3]->to_point2();
    struct Node {
        int adj[2]{-1,-1};
        int degree=0, slot=-1, reverseNext=-1;
        int follow(int prev) const {return adj[0]==prev?adj[1]:adj[0];}
        void attach(int v){ if (degree<2) adj[degree]=v; ++degree; }
    };
    std::vector<Node> nodes(m->numv);
    for (int i=0;i<ids->size;++i) {
        const int k=ids->data[i]->to_int()-1;
        if (k<0 || k>=m->numv) return &undefined;
        nodes[k].slot=i;
    }
    for (int i=0;i<m->nume;++i) {
        const auto& e=m->e[i];
        if (e.GetFlag(MN_DEAD) || e.v1<0 || e.v2<0 || e.v1>=m->numv || e.v2>=m->numv) continue;
        if (e.f2!=-1 || e.f1<0 || e.f1>=m->numf || m->f[e.f1].GetFlag(MN_DEAD)) continue;
        nodes[e.v1].attach(e.v2);
        nodes[e.v2].attach(e.v1);
        // MNMesh stores the existing face along v1 -> v2. A new face
        // sharing this border must traverse the edge in reverse.
        nodes[e.v2].reverseNext=e.v1;
    }
    int chosen[4]; bool found=false;
    for (int start=0;start<m->numv;++start) {
        const auto& first=nodes[start];
        if (first.degree!=2 || first.slot<0 || first.adj[0]<=start || first.adj[1]<=start) continue;
        int loop[4]{start,first.adj[0],-1,first.adj[1]};
        if (loop[1]==loop[3] || nodes[loop[1]].degree!=2 || nodes[loop[3]].degree!=2) continue;
        loop[2]=nodes[loop[1]].follow(start);
        if (loop[2]<=start || loop[2]==loop[3] || loop[2]==loop[1] || nodes[loop[2]].degree!=2 ||
            nodes[loop[2]].follow(loop[1])!=loop[3] || nodes[loop[3]].follow(start)!=loop[2]) continue;
        bool eligible=true;
        Point2 xy[4];
        for (int i=0;i<4;++i) {
            const auto& v=nodes[loop[i]];
            if (v.slot<0) {eligible=false;break;}
            xy[i]=pixels->data[v.slot]->to_point2();
        }
        if (!eligible) continue;
        bool inside=false;
        for (int j=0,k=3;j<4;k=j++) if (mqd_query::crossing(p,xy[j],xy[k])) inside=!inside;
        if (!inside) continue;
        // A four-sided exterior rim can also enclose the pointer. Check
        // that the required winding faces the view before counting rims.
        if (nodes[start].reverseNext==loop[3]) std::swap(loop[1],loop[3]);
        bool consistent=true;
        for (int j=0;j<4;++j) if (nodes[loop[j]].reverseNext!=loop[(j+1)%4]) consistent=false;
        if (!consistent) continue;
        const Point3 a=m->v[loop[0]].p, b=m->v[loop[1]].p,
                     c=m->v[loop[2]].p, d=m->v[loop[3]].p;
        auto* owner=args[0]->to_node();
        Matrix3 transform=owner->GetObjectTM(GetCOREInterface()->GetTime());
        const Point3 center=((a+b+c+d)*0.25f)*transform;
        transform.NoTrans();
        const auto normal=NormalizedOrZero(CrossProd(c-a,d-b)*transform);
        auto& view=GetCOREInterface()->GetActiveViewExp();
        if (!view.IsAlive() || !view.getGW()) return &undefined;
        Matrix3 eye;
        view.GetAffineTM(eye);
        const auto inverseView=Inverse(eye);
        const auto toward=NormalizedOrZero(view.IsPerspView()?inverseView.GetTrans()-center:inverseView.GetRow(2));
        if (!(DotProd(normal,toward)>0.f)) continue;
        if (found) return &false_value;
        for (int j=0;j<4;++j) chosen[j]=loop[j]+1;
        found=true;
    }
    if (!found) return &undefined;
    MAXScript_TLS* _tls=static_cast<MAXScript_TLS*>(TlsGetValue(thread_locals_index));
    one_typed_value_local_tls(Array* result);
    vl.result=new Array(4);
    for(int i:chosen) vl.result->append(Integer::intern(i));
    return_value_tls(vl.result);
}

// Called only inside the registered viewport draw callback. Max's script
// marker function toggles the z-buffer once per point; group by style here.
def_visible_primitive(MQDNativeV16DrawPreviewPoints, "MQDNativeV16DrawPreviewPoints");
Value* MQDNativeV16DrawPreviewPoints_cf(Value** args,int count) {
    check_arg_count(MQDNativeV16DrawPreviewPoints,2,count);
    if (!is_array(args[0]) || !is_array(args[1])) return &false_value;
    auto& view=GetCOREInterface()->GetActiveViewExp();
    if (!view.IsAlive() || !view.getGW()) return &false_value;
    auto& gw=*view.getGW();
    const DWORD limits=gw.getRndLimits();
    if (limits&GW_Z_BUFFER) gw.setRndLimits(limits&~GW_Z_BUFFER);
    for (int i=0; i<2; ++i) {
        auto* pts=static_cast<Array*>(args[i]);
        if (!pts->size) continue;
        gw.setColor(LINE_COLOR,i==0?Point3(70,220,135)/255.f:Point3(255,70,90)/255.f);
        gw.startMarkers();
        for (int j=0; j<pts->size; ++j) {
            if (!is_point3(pts->data[j])) continue;
            auto q=pts->data[j]->to_point3();
            gw.marker(&q,i==0?CIRCLE_MRKR:BIG_BOX_MRKR);
        }
        gw.endMarkers();
    }
    if (limits&GW_Z_BUFFER) gw.setRndLimits(limits);
    return &true_value;
}
