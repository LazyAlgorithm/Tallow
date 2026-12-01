// Joins between static collision pieces.
//
// Rapier solves every collider (and every polyline segment) on its own, so a
// body sliding across two pieces which form one flat surface also collides with
// the covered side face or corner of the next piece: it stops, hops or is thrown
// into the air. A contact against static geometry at such a join is dropped
// when its normal disagrees with the surface which is actually exposed there,
// unless the other body has sunk into that surface and needs pushing out.
// Contacts away from joins are never changed.
//
// shortcut: Rapier's automatic CCD still hits joins, so a body moving over half
// its thickness per step covers less ground on tiles while keeping its speed.
// It only filters whole pairs; patch the sweep in provider-changes if it matters.
#ifndef TALLOW_PHYSICS2D_SEAMS_H
#define TALLOW_PHYSICS2D_SEAMS_H
#include "rapier.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <unordered_map>
#include <vector>

namespace tallow_seams {

// How far from a contact point another edge still takes part in a join. Covers
// the penetration soft contacts allow at gameplay speeds.
constexpr float Reach = 0.05f;
constexpr float Outward = 0.002f;   // probe distance just outside an edge
constexpr float Inside = 0.0005f;   // slop for float error between touching pieces
// A face contact has the face's own normal, so the tolerance stays tight: a
// 3 degree error already throws a fast body upward.
constexpr float SameDirection = 0.99996f; // cos 0.5 degrees
constexpr float Sunk = 0.1f;        // deeper below a surface, every contact counts
constexpr int MaxCells = 1024;      // longer edges are searched linearly

inline R2Vector sub(R2Vector a, R2Vector b) { return {a.x-b.x,a.y-b.y}; }
inline R2Vector along(R2Vector a, R2Vector d, float t) { return {a.x+d.x*t,a.y+d.y*t}; }
inline float dot(R2Vector a, R2Vector b) { return a.x*b.x+a.y*b.y; }
inline float cross(R2Vector a, R2Vector b) { return a.x*b.y-a.y*b.x; }
inline R2Vector rotate(R2Vector v, float angle) {
    const float c = std::cos(angle), s = std::sin(angle);
    return {c*v.x-s*v.y, s*v.x+c*v.y};
}

// A collider's outline in its body's frame: a box, convex polygon or open chain,
// or the centres of a circle or capsule with their radius. Solid outlines are
// wound counterclockwise.
struct Shape { std::vector<R2Vector> vertices; bool solid; float radius = 0; };

// Andrew's monotone chain: authored polygon points may be unordered or interior.
inline std::vector<R2Vector> hull(std::vector<R2Vector> p) {
    std::sort(p.begin(),p.end(),[](R2Vector a,R2Vector b){ return a.x < b.x || (a.x == b.x && a.y < b.y); });
    if (p.size() < 3) return {};
    std::vector<R2Vector> out(p.size()*2); size_t n = 0;
    for (size_t i = 0; i < p.size(); ++i) {
        while (n >= 2 && cross(sub(out[n-1],out[n-2]),sub(p[i],out[n-2])) <= 0) --n;
        out[n++] = p[i];
    }
    for (size_t i = p.size()-1, lower = n+1; i-- > 0;) {
        while (n >= lower && cross(sub(out[n-1],out[n-2]),sub(p[i],out[n-2])) <= 0) --n;
        out[n++] = p[i];
    }
    out.resize(n-1);
    return out.size() < 3 ? std::vector<R2Vector>{} : out;
}
inline Shape place(std::vector<R2Vector> points, bool solid, float cx, float cy, float angle) {
    for (auto& v : points) { v = rotate(v,angle); v.x += cx; v.y += cy; }
    return {std::move(points),solid};
}
inline Shape box(float hx, float hy, float cx, float cy, float angle) {
    return place({{-hx,-hy},{hx,-hy},{hx,hy},{-hx,hy}},true,cx,cy,angle);
}
// A circle (halfHeight 0) or a capsule along its local Y axis.
inline Shape round(float radius, float halfHeight, float cx, float cy, float angle) {
    auto shape = place({{0,-halfHeight},{0,halfHeight}},false,cx,cy,angle);
    shape.radius = radius;
    return shape;
}
// How far a shape at `body` reaches below the line through `point` with `normal`.
inline float depth(const Shape& shape, R2Pose body, R2Vector point, R2Vector normal) {
    float lowest = INFINITY;
    for (auto v : shape.vertices) {
        v = rotate(v,body.rotation.angle);
        lowest = std::min(lowest,dot(sub({v.x+body.translation.x,v.y+body.translation.y},point),normal));
    }
    return shape.radius - lowest;
}

// World-space static geometry. Rebuilt between steps; read only during a step.
struct Edge { R2Vector a, direction, normal; float length; uint32_t piece; };
struct Piece { R2ColliderHandle collider; uint32_t first, count; bool solid; };
struct Index {
    std::vector<Edge> edges;
    std::vector<Piece> pieces;
    std::unordered_map<uint64_t, std::vector<uint32_t>> cells;
    std::unordered_map<uint64_t, uint32_t> byCollider;
    std::vector<uint32_t> large;
    static uint64_t key(R2ColliderHandle c) { return (uint64_t{c.generation} << 32) | c.index; }
    static uint64_t cell(int32_t x, int32_t y) { return (uint64_t{static_cast<uint32_t>(x)} << 32) | static_cast<uint32_t>(y); }
    static int32_t coordinate(float v) { return static_cast<int32_t>(std::floor(std::clamp(v,-1.0e9f,1.0e9f))); }
    void clear() { edges.clear(); pieces.clear(); cells.clear(); byCollider.clear(); large.clear(); }
    void add(R2ColliderHandle collider, const Shape& shape, R2Pose body) {
        const auto n = shape.vertices.size();
        if (n < 2 || shape.radius > 0) return; // round shapes have no joins to hide
        const auto piece = static_cast<uint32_t>(pieces.size());
        const auto first = static_cast<uint32_t>(edges.size());
        auto world = [&](R2Vector v) {
            v = rotate(v,body.rotation.angle);
            return R2Vector{v.x+body.translation.x,v.y+body.translation.y};
        };
        for (size_t i = 0; i + (shape.solid ? 0 : 1) < n; ++i) {
            const auto a = world(shape.vertices[i]), b = world(shape.vertices[(i+1)%n]);
            // Rotate the local difference: subtracting world points loses
            // precision far from the origin.
            const auto d = rotate(sub(shape.vertices[(i+1)%n],shape.vertices[i]),body.rotation.angle);
            const float length = std::sqrt(dot(d,d));
            if (!(length > 1.0e-6f) || !std::isfinite(length)) continue;
            const R2Vector u{d.x/length,d.y/length};
            // Outward for a counterclockwise outline; one consistent side for a chain.
            const auto id = static_cast<uint32_t>(edges.size());
            edges.push_back({a,u,{u.y,-u.x},length,piece});
            const int32_t x0 = coordinate(std::min(a.x,b.x)-Reach), x1 = coordinate(std::max(a.x,b.x)+Reach);
            const int32_t y0 = coordinate(std::min(a.y,b.y)-Reach), y1 = coordinate(std::max(a.y,b.y)+Reach);
            if ((int64_t{x1}-x0+1)*(int64_t{y1}-y0+1) > MaxCells) { large.push_back(id); continue; }
            for (int32_t x = x0; x <= x1; ++x) for (int32_t y = y0; y <= y1; ++y) cells[cell(x,y)].push_back(id);
        }
        pieces.push_back({collider,first,static_cast<uint32_t>(edges.size())-first,shape.solid});
        byCollider.emplace(key(collider),piece);
    }
};

inline float closest(const Edge& e, R2Vector p) { return std::clamp(dot(sub(p,e.a),e.direction),0.0f,e.length); }

inline bool contains(const Index& index, const Piece& piece, R2Vector p) {
    for (uint32_t i = piece.first; i < piece.first+piece.count; ++i)
        if (dot(sub(p,index.edges[i].a),index.edges[i].normal) > Inside) return false;
    return piece.count >= 3;
}

// Whether the contact at `point` on static collider `self`, with `normal`
// pointing toward the other body, is an artefact of a join.
template<class Collides>
bool ghost(const Index& index, R2ColliderHandle self, R2Vector point, R2Vector normal,
           const Shape& shape, R2Pose body, Collides collides) {
    auto own = index.byCollider.find(Index::key(self));
    if (own == index.byCollider.end()) return false;
    std::vector<uint32_t> near;
    auto consider = [&](uint32_t id) {
        const auto& e = index.edges[id];
        const auto d = sub(point,along(e.a,e.direction,closest(e,point)));
        if (dot(d,d) <= Reach*Reach && (e.piece == own->second || collides(index.pieces[e.piece].collider)))
            near.push_back(id);
    };
    auto found = index.cells.find(Index::cell(Index::coordinate(point.x),Index::coordinate(point.y)));
    if (found != index.cells.end()) for (auto id : found->second) consider(id);
    for (auto id : index.large) consider(id);
    bool join = false;
    for (auto id : near) {
        const auto piece = index.edges[id].piece;
        // Two edges of one solid outline are an ordinary corner.
        if (piece != own->second || (!index.pieces[piece].solid && id != near.front())) { join = true; break; }
    }
    if (!join) return false;

    // The middle of the other collider, which may sit away from its body origin.
    R2Vector middle{0,0};
    for (auto v : shape.vertices) { middle.x += v.x; middle.y += v.y; }
    const float count = static_cast<float>(shape.vertices.size());
    middle = rotate({middle.x/count,middle.y/count},body.rotation.angle);
    middle = {middle.x+body.translation.x,middle.y+body.translation.y};

    std::vector<R2Vector> exposed, faces;
    for (auto id : near) {
        const auto& e = index.edges[id];
        const auto& piece = index.pieces[e.piece];
        R2Vector n = e.normal;
        if (!piece.solid) {
            // A chain is two sided. The segment the other body rests over picks
            // the side, and its neighbours follow the chain's own winding.
            float best = -1, side = 0;
            for (auto j : near) {
                const auto& f = index.edges[j];
                if (f.piece != e.piece) continue;
                const float t = dot(sub(middle,f.a),f.direction);
                const float height = dot(sub(middle,f.a),f.normal);
                const float score = std::abs(height) + (t >= 0 && t <= f.length ? 1.0e6f : 0.0f);
                if (score > best) { best = score; side = height; }
            }
            if (side < 0) n = {-n.x,-n.y};
        }
        // Covered where another solid piece lies just outside it, on both sides
        // of the nearest point along the edge.
        const float inset = std::min(0.005f,e.length*0.5f), t = closest(e,point);
        bool open = false;
        for (float offset : {-0.01f,0.01f}) {
            const float s = std::clamp(t+offset,inset,e.length-inset);
            const auto probe = along(along(e.a,e.direction,s),n,Outward);
            bool covered = false;
            for (auto j : near) {
                const auto p = index.edges[j].piece;
                if (p != e.piece && index.pieces[p].solid && contains(index,index.pieces[p],probe)) { covered = true; break; }
            }
            if (!covered) { open = true; break; }
        }
        if (open) { exposed.push_back(n); faces.push_back(along(e.a,e.direction,t)); }
    }
    // Drop it only while some surface here still holds the body up on its own.
    bool held = false;
    for (size_t i = 0; i < exposed.size() && !held; ++i) held = depth(shape,body,faces[i],exposed[i]) <= Sunk;
    if (!held) return false;
    for (size_t i = 0; i < exposed.size(); ++i) {
        const auto a = exposed[i];
        if (dot(normal,a) >= SameDirection) return false;
        // Between two exposed faces: a real corner.
        for (size_t j = i+1; j < exposed.size(); ++j) {
            const auto b = exposed[j];
            const float span = cross(a,b);
            if (std::abs(span) < 0.002f) continue;
            if (cross(a,normal)/span >= 0 && cross(normal,b)/span >= 0) return false;
        }
    }
    return true;
}

}
#endif
