import Foundation

/// 一對一指派（最大化總分）。rows = B 的本地標籤、cols = A 的全域講者
public enum SpeakerAssignment {
    /// 結果：每一列對應的欄（nil = 未指派）
    public static func assign(_ m: [[Double]]) -> [Int?] {
        let n = max(m.count, m.first?.count ?? 0)
        return n <= 8 ? bruteForce(m) : hungarian(m)
    }

    public static func score(_ m: [[Double]], _ a: [Int?]) -> Double {
        a.enumerated().reduce(0) { acc, p in p.element.map { acc + m[p.offset][$0] } ?? acc }
    }

    static func padded(_ m: [[Double]]) -> ([[Double]], Int, Int, Int) {
        let r = m.count, c = m.first?.count ?? 0, n = max(r, c)
        var sq = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        for i in 0..<r { for j in 0..<c { sq[i][j] = m[i][j] } }
        return (sq, r, c, n)
    }

    /// 窮舉（≤ 8! 種）；同分時取字典序最先者
    public static func bruteForce(_ m: [[Double]]) -> [Int?] {
        let (sq, r, c, n) = padded(m)
        guard n > 0 else { return [] }
        var perm = Array(0..<n), best = perm, bestScore = -Double.infinity
        var used = Array(repeating: false, count: n)
        func rec(_ i: Int, _ acc: Double) {
            if i == n {
                if acc > bestScore + 1e-12 { bestScore = acc; best = perm }
                return
            }
            for j in 0..<n where !used[j] {
                used[j] = true; perm[i] = j
                rec(i + 1, acc + sq[i][j])
                used[j] = false
            }
        }
        rec(0, 0)
        return (0..<r).map { best[$0] < c ? best[$0] : nil }
    }

    /// Hungarian（Kuhn–Munkres，O(n³)），以 max − M 轉成最小成本
    public static func hungarian(_ m: [[Double]]) -> [Int?] {
        let (sq, r, c, n) = padded(m)
        guard n > 0 else { return [] }
        let maxV = sq.flatMap { $0 }.max() ?? 0
        let cost = sq.map { $0.map { maxV - $0 } }
        var u = Array(repeating: 0.0, count: n + 1), v = Array(repeating: 0.0, count: n + 1)
        var p = Array(repeating: 0, count: n + 1), way = Array(repeating: 0, count: n + 1)
        for i in 1...n {
            p[0] = i
            var j0 = 0
            var minv = Array(repeating: Double.infinity, count: n + 1)
            var used = Array(repeating: false, count: n + 1)
            repeat {
                used[j0] = true
                let i0 = p[j0]
                var delta = Double.infinity, j1 = 0
                for j in 1...n where !used[j] {
                    let cur = cost[i0 - 1][j - 1] - u[i0] - v[j]
                    if cur < minv[j] { minv[j] = cur; way[j] = j0 }
                    if minv[j] < delta { delta = minv[j]; j1 = j }
                }
                for j in 0...n {
                    if used[j] { u[p[j]] += delta; v[j] -= delta } else { minv[j] -= delta }
                }
                j0 = j1
            } while p[j0] != 0
            repeat {
                let j1 = way[j0]; p[j0] = p[j1]; j0 = j1
            } while j0 != 0
        }
        var rowToCol = Array(repeating: -1, count: n)
        for j in 1...n where p[j] > 0 { rowToCol[p[j] - 1] = j - 1 }
        return (0..<r).map { rowToCol[$0] >= 0 && rowToCol[$0] < c ? rowToCol[$0] : nil }
    }
}
