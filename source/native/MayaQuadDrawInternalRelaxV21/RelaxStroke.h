#pragma once
#include "RelaxPath.h"
#include <chrono>

// V21 lives in the input DLX. All Max API calls are on the tracking thread.
// Use the same target BVH that the recognizer already populated before the press.
namespace {
#include "RelaxSurface.h"

using BrushClock = std::chrono::steady_clock;
static double elapsedMs(BrushClock::time_point start) {
    return std::chrono::duration<double, std::milli>(BrushClock::now() - start).count();
}

static Object* baseOf(INode* n) {
    auto* obj = n ? n->GetObjectRef() : nullptr;
    return obj ? obj->FindBaseObject() : nullptr;
}

static void notifyRelax(EPoly& ep, MNMesh& mesh) {
    mesh.InvalidateGeomCache();
    ep.LocalDataChanged(GEOM_CHANNEL);
    ep.RefreshScreen();
}

struct BrushVertex {
    Point3 world, normal{0,0,0}, projected;
    float x = 0, y = 0;
    int visible = -1;
    bool fixed = false;
    int change = -1;
};

struct BrushChange { int id; Point3 before, after; };

class BrushUndo final : public RestoreObj {
    AnimHandle base_;
    int nv_, ne_, nf_;
    std::vector<BrushChange> changes_;
    void apply(bool forward) {
        Object* base = static_cast<Object*>(Animatable::GetAnimByHandle(base_));
        auto* ep = base ? static_cast<EPoly*>(base->GetInterface(EPOLY_INTERFACE)) : nullptr;
        auto* m = ep ? ep->GetMeshPtr() : nullptr;
        if (!m || m->numv != nv_ || m->nume != ne_ || m->numf != nf_) return;
        for (const auto& row : changes_) {
            // Even a same-count topology replacement must not receive another
            // edit's coordinates. A record is all-or-nothing.
            if (m->v[row.id].GetFlag(MN_DEAD) ||
                LengthSquared(m->v[row.id].p-(forward ? row.before : row.after)) != 0.f) return;
        }
        for (const auto& row : changes_) m->v[row.id].p = forward ? row.after : row.before;
        notifyRelax(*ep, *m);
    }
public:
    BrushUndo(AnimHandle base, MNMesh& mesh, std::vector<BrushChange>&& changes)
        : base_(base), nv_(mesh.numv), ne_(mesh.nume), nf_(mesh.numf), changes_(std::move(changes)) {}
    void Restore(int) override { apply(false); }
    void Redo() override { apply(true); }
    int Size() override { return int(sizeof(*this) + changes_.capacity() * sizeof(BrushChange)); }
    TSTR Description() override { return TSTR(_T("MQD Relax")); }
};

struct BrushStats {
    int moves = 0, dabs = 0, updates = 0, count = 0, skipped = 0;
    double begin = 0, steps = 0, peak = 0, end = 0;
};

class BrushStroke {
    AnimHandle owner_ = 0, target_ = 0, base_ = 0;
    TimeValue time_ = 0;
    Matrix3 tm_, inv_, view_;
    HWND hwnd_ = nullptr;
    int nv_=0, ne_=0, nf_=0, width_=0, height_=0;
    float radius_=0, focus_=0, strength_=0, offset_=0, dpi_=1;
    std::vector<BrushVertex> vertices_;
    std::vector<BrushChange> changes_;
    std::vector<int> affected_;
    mqd_relax::Path path_;
    BrushStats stats_;
    bool active_ = false;

    static bool idle() {
        return !theHold.Holding() && !theHold.IsSuspended() && !theHold.RestoreOrRedoing()
            && !theHold.IsUndoDisabled() && !theHold.GetBeginDepth() && !theHold.GetSuperBeginDepth();
    }
    MNMesh* editable(EPoly*& ep) const {
        auto* obj = static_cast<Object*>(Animatable::GetAnimByHandle(base_));
        ep = obj ? static_cast<EPoly*>(obj->GetInterface(EPOLY_INTERFACE)) : nullptr;
        auto* m = ep ? ep->GetMeshPtr() : nullptr;
        return m && m->numv==nv_ && m->nume==ne_ && m->numf==nf_ ? m : nullptr;
    }

    bool sameContext(ViewExp& vp) const {
        auto* owner = static_cast<INode*>(Animatable::GetAnimByHandle(owner_));
        auto* target = static_cast<INode*>(Animatable::GetAnimByHandle(target_));
        if (!owner || !target || !vp.IsAlive() || vp.GetHWnd()!=hwnd_ || !vp.getGW() ||
            GetCOREInterface()->GetTime()!=time_ || baseOf(owner)!=Animatable::GetAnimByHandle(base_) ||
            !NearlyEqual(owner->GetObjectTM(time_),tm_) ||
            !g_targetTriangleCache.valid || g_targetTriangleCache.nodeHandle!=target->GetHandle() ||
            !NearlyEqual(target->GetObjectTM(time_),g_targetTriangleCache.objectTM)) return false;
        Matrix3 view;
        vp.GetAffineTM(view);
        return NearlyEqual(view_,view) && vp.getGW()->getWinSizeX()==width_ && vp.getGW()->getWinSizeY()==height_;
    }

    bool place(BrushVertex& v, Point3 delta, float shortest) {
        // Restrict each move to a fraction of the shortest incident edge.
        // Slide along the tangent, reattach in world space, apply PDOffset once.
        if (LengthSquared(v.normal)==0.f) {
            Contact old;
            NearestContact(0, v.world, nullptr, old);
            if (!(LengthSquared(old.normal)>0.f)) return false;
            v.normal = old.normal;
        }
        delta -= v.normal * DotProd(delta, v.normal);
        const float len = Length(delta);
        if (!(len > shortest * 1.e-6f)) return false;
        const float limit = shortest * 0.22f;
        if (len > limit) delta *= limit/len;
        const Point3 tentative = v.world - v.normal * offset_ + delta;
        Contact hit;
        hit.dist2 = (limit + std::abs(offset_) + 1.e-6f) * (limit + std::abs(offset_) + 1.e-6f);
        NearestContact(0, tentative, &v.normal, hit);
        if (!(LengthSquared(hit.normal)>0.f)) return false;
        const Point3 p = hit.point + hit.normal * offset_;
        if (!(LengthSquared(p-v.world) <= limit*limit)) return false;
        v.projected = p;
        v.normal = hit.normal;
        return true;
    }

    // Sample every vertex from the same generation. Applying each displacement
    // immediately would pull the grid along vertex numbering order.
    bool dab(MNMesh& m, ViewExp& vp, GraphicsWindow& gw, float x, float y, float step) {
        ++stats_.dabs;
        affected_.clear();
        for (int i=0; i<nv_; ++i) {
            auto& v = vertices_[i];
            const float dx = x-v.x, dy = y-v.y;
            if (v.fixed || std::abs(dx)>=radius_ || std::abs(dy)>=radius_) continue;
            const float w = mqd_relax::weight(std::sqrt(dx*dx+dy*dy)/radius_, focus_);
            if (w<=0.f) continue;
            if (v.visible < 0) {
                v.visible = CandidateBelongsToVisibleSurfaceLayer(v.world,vp,gw,
                    std::max(0.01f,std::abs(offset_)*1.5f)) ? 1 : 0;
                if (!v.visible) ++stats_.skipped;
            }
            if (!v.visible) continue;
            Point3 delta(0,0,0);
            float minD2 = std::numeric_limits<float>::max();
            const Tab<int>& edges = m.GetVEdge()[i];
            for (int j=0; j<edges.Count(); ++j) {
                const auto& e = m.e[edges[j]];
                const int other = e.v1==i ? e.v2 : e.v1;
                const Point3 d = vertices_[other].world-v.world;
                minD2 = std::min(minD2, LengthSquared(d));
                delta += d;
            }
            if (!(minD2>0)) continue;
            delta *= mqd_relax::blend(w,strength_,step)/float(edges.Count());
            if (place(v,delta,std::sqrt(minD2))) affected_.push_back(i);
        }

        bool moved = false;
        for (int i : affected_) {
            auto& v = vertices_[i];
            const Point3 local = m.v[i].p + VectorTransform(inv_,v.projected-v.world);
            if (!(LengthSquared(local-m.v[i].p)>0.f)) continue;
            if (v.change<0) {
                v.change = static_cast<int>(changes_.size());
                changes_.push_back({i,m.v[i].p,local});
            } else {
                changes_[v.change].after = local;
            }
            m.v[i].p = local;
            v.world = local*tm_;
            Point3 screen;
            gw.transPoint(&v.world,&screen);
            v.x = screen.x / dpi_;
            v.y = screen.y / dpi_;
            moved = true;
        }
        return moved;
    }

public:
    bool active() const { return active_; }
    const BrushStats& stats() const { return stats_; }

    bool begin(INode* owner, INode* target, float radius, float focus, float strength, float offset) {
        const auto t = BrushClock::now();
        if (active_ || !owner || !target || owner==target || !idle() || !(strength>0.f)
            || !std::isfinite(strength) || !std::isfinite(radius) || !std::isfinite(focus) || !std::isfinite(offset)) return false;
        auto& vp = GetCOREInterface()->GetActiveViewExp();
        auto* ep = EPolyFromNode(owner);
        auto* m = ep ? ep->GetMeshPtr() : nullptr;
        if (!m || m->numv<=0 || !vp.IsAlive() || !vp.getGW() || !vp.GetHWnd()) return false;
        if (!m->GetFlag(MN_MESH_FILLED_IN)) m->FillInMesh();
        if (!m->GetVEdge() || !BuildTargetTriangleCache(target)) return false;
        stats_ = {};
        owner_ = Animatable::GetHandleByAnim(owner);
        target_ = Animatable::GetHandleByAnim(target);
        base_ = Animatable::GetHandleByAnim(baseOf(owner));
        time_ = GetCOREInterface()->GetTime();
        tm_ = owner->GetObjectTM(time_);
        const double det = mqd_visibility::Dot(Precise(tm_.GetRow(0)),
            mqd_visibility::Cross(Precise(tm_.GetRow(1)), Precise(tm_.GetRow(2))));
        if (!std::isfinite(det) || det == 0) return false;
        inv_ = Inverse(tm_);
        hwnd_ = vp.GetHWnd();
        vp.GetAffineTM(view_);
        auto& gw = *vp.getGW();
        width_ = gw.getWinSizeX();
        height_ = gw.getWinSizeY();
        dpi_ = ScriptToViewportPixelScale(vp);
        radius_ = std::clamp(radius,1.f,500.f);
        focus_ = std::clamp(focus*0.01f,0.f,1.f);
        strength_ = std::min(strength,1.f);
        offset_ = offset;

        nv_=m->numv; ne_=m->nume; nf_=m->numf;
        vertices_.clear();
        vertices_.resize(nv_);
        changes_.clear();
        path_ = {};
        const Matrix3 saved = gw.getTransform();
        gw.setTransform(Matrix3());
        for (int i=0; i<nv_; ++i) {
            auto& v = vertices_[i];
            v.world = m->v[i].p * tm_;
            const Tab<int>& edges = m->GetVEdge()[i];
            v.fixed = m->v[i].GetFlag(MN_DEAD|MN_HIDDEN) || edges.Count()<3;
            for (int k=0; k<edges.Count() && !v.fixed; ++k) {
                if (edges[k]<0 || edges[k]>=ne_) { v.fixed=true; break; }
                const auto& e = m->e[edges[k]];
                v.fixed = e.GetFlag(MN_DEAD) || e.f1<0 || e.f2<0 || e.f1>=nf_ || e.f2>=nf_ ||
                    m->f[e.f1].GetFlag(MN_DEAD|MN_HIDDEN) || m->f[e.f2].GetFlag(MN_DEAD|MN_HIDDEN) ||
                    e.v1<0 || e.v2<0 || e.v1>=nv_ || e.v2>=nv_ ||
                    m->v[e.v1].GetFlag(MN_DEAD) || m->v[e.v2].GetFlag(MN_DEAD);
            }
            if (v.fixed) continue;
            Point3 screen;
            gw.transPoint(&v.world,&screen);
            v.x = screen.x / dpi_;
            v.y = screen.y / dpi_;
            if (!std::isfinite(v.x) || !std::isfinite(v.y)) v.fixed = true;
        }
        gw.setTransform(saved);
        active_=true;
        stats_.begin=elapsedMs(t);
        return true;
    }

    bool step(double x, double y) {
        const auto t = BrushClock::now();
        if (!active_) return false;
        EPoly* ep=nullptr;
        MNMesh* m = editable(ep);
        auto& vp = GetCOREInterface()->GetActiveViewExp();
        if (!m || !m->GetFlag(MN_MESH_FILLED_IN) || !m->GetVEdge() || !sameContext(vp) || !idle()) {
            end(true);
            return false;
        }
        ++stats_.moves;
        if (!(x>=0 && y>=0 && x*dpi_<width_ && y*dpi_<height_)) {
            path_ = {};
            return false;
        }
        auto& gw = *vp.getGW();
        const Matrix3 saved = gw.getTransform();
        gw.setTransform(Matrix3());
        bool changed = false;
        try {
            path_.feed(x,y,radius_,[&](double px,double py,double step) {
                if (dab(*m,vp,gw,float(px),float(py),float(step))) changed=true;
            });
        } catch (...) {
            gw.setTransform(saved);
            end(true);
            return false;
        }
        gw.setTransform(saved);
        if (changed) {
            ++stats_.updates;
            stats_.count=int(changes_.size());
            notifyRelax(*ep,*m);
        }
        const double dt = elapsedMs(t);
        stats_.steps+=dt;
        stats_.peak=std::max(dt,stats_.peak);
        return changed;
    }

    bool end(bool cancel) {
        const auto t = BrushClock::now();
        if (!active_) return false;
        active_ = false;
        EPoly* ep = nullptr;
        auto* m = editable(ep);
        bool ok = false;
        if (m && !changes_.empty()) {
            for (const auto& row : changes_) {
                if (m->v[row.id].GetFlag(MN_DEAD) || LengthSquared(m->v[row.id].p-row.after) != 0.f)
                    return false;
            }
            if (!cancel && idle() && sameContext(GetCOREInterface()->GetActiveViewExp())) {
                auto* record = new BrushUndo(base_,*m,std::move(changes_));
                theHold.Begin();
                if (theHold.Put(record)) {
                    theHold.Accept(_T("MQD Relax"));
                    ok = true;
                } else {
                    record->Restore(0);
                    delete record;
                    theHold.Cancel();
                }
            } else {
                for (const auto& row : changes_) m->v[row.id].p = row.before;
                notifyRelax(*ep,*m);
            }
        }
        changes_.clear();
        stats_.end=elapsedMs(t);
        return cancel || ok;
    }
};

BrushStroke g_brush;
}

def_visible_primitive(MQDRelaxBegin, "MQDRelaxBegin");
def_visible_primitive(MQDRelaxStep, "MQDRelaxStep");
def_visible_primitive(MQDRelaxEnd, "MQDRelaxEnd");
def_visible_primitive(MQDRelaxCancel, "MQDRelaxCancel");
def_visible_primitive(MQDRelaxStatus, "MQDRelaxStatus");

Value* MQDRelaxBegin_cf(Value** args, int count) {
    check_arg_count(MQDRelaxBegin,6,count);
    return g_brush.begin(args[0]->to_node(),args[1]->to_node(),args[2]->to_float(),
        args[3]->to_float(),args[4]->to_float(),args[5]->to_float()) ? &true_value : &false_value;
}
Value* MQDRelaxStep_cf(Value** args, int count) {
    check_arg_count(MQDRelaxStep,2,count);
    return g_brush.step(args[0]->to_float(),args[1]->to_float()) ? &true_value : &false_value;
}
Value* MQDRelaxEnd_cf(Value**, int count) {
    check_arg_count(MQDRelaxEnd,0,count);
    return g_brush.end(false) ? &true_value : &false_value;
}
Value* MQDRelaxCancel_cf(Value**, int count) {
    check_arg_count(MQDRelaxCancel,0,count);
    return g_brush.end(true) ? &true_value : &false_value;
}

Value* MQDRelaxStatus_cf(Value**, int count) {
    check_arg_count(MQDRelaxStatus,0,count);
    const auto& s=g_brush.stats();
    wchar_t buffer[512];
    swprintf_s(buffer,L"active=%d moves=%d dabs=%d updates=%d vertices=%d occluded=%d beginMs=%.3f stepTotalMs=%.3f peakMs=%.3f endMs=%.3f",
        int(g_brush.active()),s.moves,s.dabs,s.updates,s.count,s.skipped,s.begin,s.steps,s.peak,s.end);
    return new String(buffer);
}
