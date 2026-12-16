#pragma once

// Included in V16's private namespace. Reuse its surface cache for every
// dab, including visibility and offsets. Never project through the camera.
    Point3 ClosestPointOnTriangle(
        const Point3& point,
        const Point3& a,
        const Point3& b,
        const Point3& c)
    {
        // Real-Time Collision Detection, Christer Ericson, section 5.1.5.
        // This is view independent: no screen coordinate or DPI conversion is
        // involved in the surface constraint.
        const Point3 ab = b - a;
        const Point3 ac = c - a;
        const Point3 ap = point - a;
        const float d1 = DotProd(ab, ap);
        const float d2 = DotProd(ac, ap);
        if (d1 <= 0.0f && d2 <= 0.0f)
        {
            return a;
        }

        const Point3 bp = point - b;
        const float d3 = DotProd(ab, bp);
        const float d4 = DotProd(ac, bp);
        if (d3 >= 0.0f && d4 <= d3)
        {
            return b;
        }

        const float vc = d1 * d4 - d3 * d2;
        if (vc <= 0.0f && d1 >= 0.0f && d3 <= 0.0f)
        {
            const float v = d1 / (d1 - d3);
            return a + ab * v;
        }

        const Point3 cp = point - c;
        const float d5 = DotProd(ab, cp);
        const float d6 = DotProd(ac, cp);
        if (d6 >= 0.0f && d5 <= d6)
        {
            return c;
        }

        const float vb = d5 * d2 - d1 * d6;
        if (vb <= 0.0f && d2 >= 0.0f && d6 <= 0.0f)
        {
            const float w = d2 / (d2 - d6);
            return a + ac * w;
        }

        const float va = d3 * d6 - d5 * d4;
        if (va <= 0.0f && (d4 - d3) >= 0.0f && (d5 - d6) >= 0.0f)
        {
            const Point3 bc = c - b;
            const float w = (d4 - d3) / ((d4 - d3) + (d5 - d6));
            return b + bc * w;
        }

        const float denominator = 1.0f / (va + vb + vc);
        const float v = vb * denominator;
        const float w = vc * denominator;
        return a + ab * v + ac * w;
    }

    struct Contact
    {
        Point3 point{0,0,0}, normal{0,0,0};
        float dist2 = std::numeric_limits<float>::max();
    };

    float BoxDistanceSq(const VisibilityBvhNode& box, const Point3& p)
    {
        float d = 0;
        for (int k = 0; k < 3; ++k) {
            const float a = p[k] - std::clamp(p[k], box.minimum[k], box.maximum[k]);
            d += a * a;
        }
        return d;
    }

    void NearestContact(int id, const Point3& p, const Point3* normal, Contact& best)
    {
        const auto& cache = g_targetTriangleCache;
        const auto& node = cache.bvhNodes[id];
        if (node.IsLeaf()) {
            for (int i = node.first; i < node.first + node.count; ++i) {
                const auto& tri = cache.triangles[cache.triangleOrder[i]];
                if (normal && DotProd(tri.normal, *normal) < 0.15f) continue;
                const Point3 q = ClosestPointOnTriangle(p, tri.a, tri.b, tri.c);
                const float d2 = LengthSquared(q - p);
                if (d2 < best.dist2) best = {q, tri.normal, d2};
            }
            return;
        }
        int a = node.left, b = node.right;
        float da = BoxDistanceSq(cache.bvhNodes[a], p), db = BoxDistanceSq(cache.bvhNodes[b], p);
        if (db < da) { std::swap(a, b); std::swap(da, db); }
        if (da < best.dist2) NearestContact(a, p, normal, best);
        if (db < best.dist2) NearestContact(b, p, normal, best);
    }
