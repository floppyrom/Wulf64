// Package dijkstra stands in for github.com/RyanCarrier/dijkstra, which TSCrunch uses to find the
// cheapest way through a file's tokens (tools/setup.sh). That one goes through its arcs in Go's
// random map order, so of equally cheap ways it takes another one each time, and no two builds are
// the same. This one takes the same way every time. All arcs lead forward.
package dijkstra

import (
	"errors"
	"math"
	"sort"
)

type arc struct {
	from int
	cost int64
}

// Graph has, by vertex, the arcs that lead to it.
type Graph struct{ arcs map[int][]arc }

// BestPath is the cheapest path between two vertices.
type BestPath struct {
	Distance int64
	Path     []int
}

func NewGraph() *Graph { return &Graph{map[int][]arc{}} }

func (g *Graph) AddVertex(int) {}

func (g *Graph) AddArc(from, to int, cost int64) error {
	if from >= to {
		return errors.New("an arc that does not lead forward")
	}
	g.arcs[to] = append(g.arcs[to], arc{from, cost})
	return nil
}

// Shortest is the cheapest path. Of two ways to a vertex that cost the same it takes the one over
// the vertex that is reached at the lower cost, then the one over the vertex further back.
func (g *Graph) Shortest(src, dest int) (BestPath, error) {
	cost, last := map[int]int64{src: 0}, map[int]int{}
	for to := src + 1; to <= dest; to++ {
		arcs := g.arcs[to]
		sort.Slice(arcs, func(i, j int) bool { return arcs[i].from < arcs[j].from })
		best := arc{-1, math.MaxInt64}
		for _, a := range arcs {
			before, reached := cost[a.from]
			if !reached {
				continue
			}
			total := before + a.cost
			if total < best.cost || (total == best.cost && before < cost[best.from]) {
				best = arc{a.from, total}
			}
		}
		if best.from >= 0 {
			cost[to], last[to] = best.cost, best.from
		}
	}
	if _, reached := cost[dest]; !reached {
		return BestPath{}, errors.New("no path")
	}
	path := []int{dest}
	for path[0] != src {
		path = append([]int{last[path[0]]}, path...)
	}
	return BestPath{cost[dest], path}, nil
}
