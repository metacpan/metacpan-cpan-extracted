#include "hexgrid_core.h"

HexCube hex_oddr_to_cube(HexOddr coord) {
    int col = coord.col;
    int row = coord.row;
    int q = col - ((row - (row & 1)) / 2);
    int r = row;
    int s = -q - r;
    HexCube c;
    c.q = q;
    c.r = r;
    c.s = s;
    return c;
}

HexOddr hex_cube_to_oddr(HexCube cube) {
    int q = cube.q;
    int r = cube.r;
    int col = q + ((r - (r & 1)) / 2);
    int row = r;
    HexOddr o;
    o.col = col;
    o.row = row;
    return o;
}

static int int_abs(int x) {
    return x < 0 ? -x : x;
}

static int int_max(int a, int b) {
    return a > b ? a : b;
}

int hex_distance(HexOddr a, HexOddr b) {
    HexCube ca = hex_oddr_to_cube(a);
    HexCube cb = hex_oddr_to_cube(b);
    return int_max(int_abs(ca.q - cb.q), int_max(int_abs(ca.r - cb.r), int_abs(ca.s - cb.s)));
}

int hex_is_collinear(HexOddr a, HexOddr b) {
    HexCube ca;
    HexCube cb;
    if (a.col == b.col && a.row == b.row) return 0;
    ca = hex_oddr_to_cube(a);
    cb = hex_oddr_to_cube(b);
    return (ca.q == cb.q || ca.r == cb.r || ca.s == cb.s) ? 1 : 0;
}

HexOddr hex_neighbor(HexOddr coord, int dir_index) {
    int c = coord.col;
    int r = coord.row;
    int parity = r & 1;
    int dc = 0;
    int dr = 0;
    HexOddr res;

    dir_index = (dir_index % 6 + 6) % 6;

    switch (dir_index) {
        case 0: dc = +1; dr = 0; break;
        case 1: dc = parity == 0 ? 0 : +1; dr = -1; break;
        case 2: dc = parity == 0 ? -1 : 0; dr = -1; break;
        case 3: dc = -1; dr = 0; break;
        case 4: dc = parity == 0 ? -1 : 0; dr = +1; break;
        case 5: dc = parity == 0 ? 0 : +1; dr = +1; break;
    }

    res.col = c + dc;
    res.row = r + dr;
    return res;
}

void hex_neighbors(HexOddr coord, HexOddr out_neighbors[6]) {
    int i;
    for (i = 0; i < 6; i++) {
        out_neighbors[i] = hex_neighbor(coord, i);
    }
}

int hex_collinear_ray(HexOddr from, HexOddr to, HexOddr* out_ray, int max_length) {
    HexCube c_from;
    HexCube c_to;
    int dist;
    int dq;
    int dr;
    int ds;
    int count;
    int step;

    if (out_ray == NULL || !hex_is_collinear(from, to) || max_length <= 0) {
        return 0;
    }

    c_from = hex_oddr_to_cube(from);
    c_to   = hex_oddr_to_cube(to);
    dist   = hex_distance(from, to);
    if (dist <= 0) return 0;

    dq = (c_to.q > c_from.q) ? 1 : (c_to.q < c_from.q) ? -1 : 0;
    dr = (c_to.r > c_from.r) ? 1 : (c_to.r < c_from.r) ? -1 : 0;
    ds = (c_to.s > c_from.s) ? 1 : (c_to.s < c_from.s) ? -1 : 0;

    count = dist < max_length ? dist : max_length;

    for (step = 1; step <= count; step++) {
        HexCube step_cube;
        step_cube.q = c_from.q + dq * step;
        step_cube.r = c_from.r + dr * step;
        step_cube.s = c_from.s + ds * step;
        out_ray[step - 1] = hex_cube_to_oddr(step_cube);
    }

    return count;
}
