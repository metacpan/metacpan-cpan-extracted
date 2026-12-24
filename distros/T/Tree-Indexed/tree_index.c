#include <stdio.h>
#include <stdlib.h>
#include "tree_index.h"

void tree_index_free(tree_index* t);

static void ensure(tree_index* t, int idx) {
    if (idx < t->capacity) return;

    int newcap = t->capacity * 2;
    while (newcap <= idx) newcap *= 2;

    #define REALLOC(field) do { \
        int *p_ = realloc(t->field, (size_t)newcap * sizeof(int)); \
        if (!p_) { fputs("tree_index: out of memory\n", stderr); abort(); } \
        t->field = p_; \
    } while (0)

    REALLOC(parent);
    REALLOC(first_child);
    REALLOC(last_child);
    REALLOC(next_sibling);
    REALLOC(prev_sibling);
    REALLOC(height);
    REALLOC(width);
    REALLOC(freed);
    {
        char *s_ = realloc(t->state, (size_t)newcap);
        if (!s_) { fputs("tree_index: out of memory\n", stderr); abort(); }
        t->state = s_;
    }

    for (int i = t->capacity; i < newcap; i++) {
        t->parent[i]       = 0;
        t->first_child[i]  = 0;
        t->last_child[i]   = 0;
        t->next_sibling[i] = 0;
        t->prev_sibling[i] = 0;
        t->height[i]       = 0;
        t->width[i]        = 0;
        t->state[i]        = TI_LIVE;
    }

    t->capacity = newcap;
}

int tree_index_valid(const tree_index* t, int idx) {
    return idx >= 1 && idx < t->next_index && t->state[idx] != TI_FREE;
}

tree_index* tree_index_new() {
    tree_index* t = malloc(sizeof(tree_index));
    if (!t) return NULL;

    t->capacity = 1024;
    t->next_index = 1;

    t->parent       = malloc(1024 * sizeof(int));
    t->first_child  = malloc(1024 * sizeof(int));
    t->last_child   = malloc(1024 * sizeof(int));
    t->next_sibling = malloc(1024 * sizeof(int));
    t->prev_sibling = malloc(1024 * sizeof(int));
    t->height       = malloc(1024 * sizeof(int));
    t->width        = malloc(1024 * sizeof(int));
    t->freed        = malloc(1024 * sizeof(int));
    t->state        = malloc(1024);
    t->nfreed = 0;
    t->track_metrics = 0;

    if (!t->parent || !t->first_child || !t->last_child ||
        !t->next_sibling || !t->prev_sibling || !t->height || !t->width || !t->freed || !t->state) {
        tree_index_free(t);
        return NULL;
    }
    for (int i = 0; i < 1024; i++) {
        t->parent[i]       = 0;
        t->first_child[i]  = 0;
        t->last_child[i]   = 0;
        t->next_sibling[i] = 0;
        t->prev_sibling[i] = 0;
        t->state[i]        = TI_LIVE;
    }
    tree_index_add_node(t);
    return t;
}

void tree_index_free(tree_index* t) {
    if (!t) return;
    free(t->parent);
    free(t->first_child);
    free(t->last_child);
    free(t->next_sibling);
    free(t->prev_sibling);
    free(t->height);
    free(t->width);
    free(t->freed);
    free(t->state);
    free(t);
}

int tree_index_add_node(tree_index* t) {
    int idx;
    if (t->nfreed) {
        idx = t->freed[--t->nfreed];    /* all links were cleared */
    } else {
        idx = t->next_index++;
        ensure(t, idx);
    }
    t->state[idx] = TI_LIVE;
    t->height[idx] = 1;
    t->width[idx] = 1;
    return idx;
}

void tree_index_parent(tree_index* t, int idx, int val) {
    if (!tree_index_valid(t, idx) || (val != 0 && !tree_index_valid(t, val))) return;
    t->parent[idx] = val;
}

int tree_index_get_parent(tree_index* t, int idx) { return tree_index_valid(t, idx) ? t->parent[idx] : 0; }

void tree_index_first_child(tree_index* t, int idx, int val) {
    if (!tree_index_valid(t, idx) || (val != 0 && !tree_index_valid(t, val))) return;
    t->first_child[idx] = val;
}

int tree_index_get_first_child(tree_index* t, int idx) { return tree_index_valid(t, idx) ? t->first_child[idx] : 0; }

void tree_index_last_child(tree_index* t, int idx, int val) {
    if (!tree_index_valid(t, idx) || (val != 0 && !tree_index_valid(t, val))) return;
    t->last_child[idx] = val;
}

int tree_index_get_last_child(tree_index* t, int idx) { return tree_index_valid(t, idx) ? t->last_child[idx] : 0; }

void tree_index_next_sibling(tree_index* t, int idx, int val) {
    if (!tree_index_valid(t, idx) || (val != 0 && !tree_index_valid(t, val))) return;
    t->next_sibling[idx] = val;
}

int tree_index_get_next_sibling(tree_index* t, int idx) { return tree_index_valid(t, idx) ? t->next_sibling[idx] : 0; }

void tree_index_prev_sibling(tree_index* t, int idx, int val) {
    if (!tree_index_valid(t, idx) || (val != 0 && !tree_index_valid(t, val))) return;
    t->prev_sibling[idx] = val;
}

int tree_index_get_prev_sibling(tree_index* t, int idx) { return tree_index_valid(t, idx) ? t->prev_sibling[idx] : 0; }

static void unlink_row(tree_index *t, int idx) {
    int pid = t->parent[idx];
    int prev = t->prev_sibling[idx];
    int next = t->next_sibling[idx];
    if (prev != 0) t->next_sibling[prev] = next;
    else            t->first_child[pid]   = next;
    if (next != 0) t->prev_sibling[next] = prev;
    else            t->last_child[pid]    = prev;
    t->parent[idx] = 0;
    t->prev_sibling[idx] = 0;
    t->next_sibling[idx] = 0;
}

static void free_row(tree_index *t, int idx) {
    t->state[idx] = TI_FREE;
    t->freed[t->nfreed++] = idx;
}

/* a held row goes once it has no children; that may empty its parent too */
static void reap(tree_index *t, int idx) {
    while (idx != 0 && t->state[idx] == TI_HELD && t->first_child[idx] == 0) {
        int pid = t->parent[idx];
        if (pid != 0) unlink_row(t, idx);
        free_row(t, idx);
        idx = pid;
    }
}

void tree_index_remove_node(tree_index* t, int idx) {
    if (!tree_index_valid(t, idx)) return;
    int pid = t->parent[idx];
    if (pid == 0) return;
    unlink_row(t, idx);
    if (t->track_metrics) {
        tree_index_refit_height(t, pid);
        tree_index_refit_width(t, pid);
    }
    reap(t, pid);
}

void tree_index_release_node(tree_index *t, int idx) {
    if (idx == 1 || !tree_index_valid(t, idx)) return;
    t->state[idx] = TI_HELD;
    reap(t, idx);
}

int tree_index_attach_child(tree_index* t, int pid, int idx, int pos) {
    if (!tree_index_valid(t, pid) || !tree_index_valid(t, idx)) return 0;
    if (idx == 1 || pid == idx) return 0; /* root stays root; no self-attach */
    if (t->state[pid] != TI_LIVE) return 0;

    /* Check for ancestry cycle: is 'pid' a descendant of 'idx'? */
    for (int p = pid; p != 0; p = t->parent[p]) {
        if (p == idx) return 0;
    }

    if (t->parent[idx] != 0) {
        tree_index_remove_node(t, idx);
    }

    tree_index_parent(t, idx, pid);

    if (t->track_metrics) {
        /* like Tree::Simple: a leaf gives up its own width, and the height
           only grows here */
        int delta = t->width[idx] - (t->first_child[pid] == 0 ? 1 : 0);
        int h = t->height[idx];
        for (int p = pid; p != 0; p = t->parent[p]) t->width[p] += delta;
        for (int p = pid; p != 0 && t->height[p] <= h; p = t->parent[p])
            t->height[p] = ++h;
    }

    int first = t->first_child[pid];
    if (first == 0) {
        t->first_child[pid] = idx;
        t->last_child[pid]  = idx;
        return 1;
    }

    if (pos == 0) {
        t->next_sibling[idx] = first;
        t->prev_sibling[first] = idx;
        t->first_child[pid] = idx;
        t->prev_sibling[idx] = 0; // Ensure new start has no prev
        return 1;
    }

    int cur = first;
    if (pos > 0) {
        int i = 0;
        while (cur != 0 && i < pos - 1) {
            int nxt = t->next_sibling[cur];
            if (nxt == 0) break;
            cur = nxt;
            i++;
        }
    }

    if (pos < 0 || t->next_sibling[cur] == 0) {
        int last = t->last_child[pid];
        t->next_sibling[last] = idx;
        t->prev_sibling[idx] = last;
        t->last_child[pid] = idx;
        return 1;
    }

    int next = t->next_sibling[cur];
    t->next_sibling[cur] = idx;
    t->prev_sibling[idx] = cur;
    t->next_sibling[idx] = next;
    if (next != 0) t->prev_sibling[next] = idx;
    return 1;
}

int tree_index_get_width(tree_index *t, int root_idx) {
    int leaves = 0;
    if (!tree_index_valid(t, root_idx)) return 0;
    int *stack = malloc((size_t)t->next_index * sizeof(int));
    if (!stack) return 0;
    int sp = 0;
    stack[sp++] = root_idx;
    while (sp > 0) {
        int idx = stack[--sp];
        if (t->first_child[idx] == 0) leaves++;
        else {
            int cur = t->first_child[idx];
            while (cur != 0) {
                stack[sp++] = cur;
                cur = t->next_sibling[cur];
            }
        }
    }
    free(stack);
    return leaves;
}

int tree_index_get_height(tree_index *t, int root_idx) {
    if (root_idx < 1 || root_idx >= t->next_index) return 0;

    int max_h = 0;
    int *stack = malloc((size_t)t->next_index * 2 * sizeof(int));
    if (!stack) return 0;
    int sp = 0;

    // Start at level 0
    stack[sp++] = root_idx; stack[sp++] = 0;

    while (sp > 0) {
        int h = stack[--sp]; int idx = stack[--sp];
        if (h > max_h) max_h = h;

        int cur = t->first_child[idx];
        while (cur != 0) {
            stack[sp++] = cur; stack[sp++] = h + 1;
            cur = t->next_sibling[cur];
        }
    }
    free(stack);
    return max_h; /* leaf = 0 */
}

int tree_index_get_size(tree_index *t, int idx) {
    if (idx < 1 || idx >= t->next_index) return 0;

    int count = 0;
    int *stack = malloc((size_t)t->next_index * sizeof(int));
    if (!stack) return 0;
    int sp = 0;

    stack[sp++] = idx;
    while (sp > 0) {
        int current = stack[--sp];
        count++;
        int child = t->first_child[current];
        while (child != 0) {
            stack[sp++] = child;
            child = t->next_sibling[child];
        }
    }
    free(stack);
    return count;
}



/* recompute from the children, upwards until nothing changes */
void tree_index_refit_height(tree_index *t, int idx) {
    for (; idx != 0; idx = t->parent[idx]) {
        int max = 0;
        for (int c = t->first_child[idx]; c != 0; c = t->next_sibling[c])
            if (t->height[c] > max) max = t->height[c];
        if (t->height[idx] == max + 1) return;
        t->height[idx] = max + 1;
    }
}

/* Tree::Simple recomputes the width of every ancestor (0 without children) */
void tree_index_refit_width(tree_index *t, int idx) {
    for (; idx != 0; idx = t->parent[idx]) {
        int sum = 0;
        for (int c = t->first_child[idx]; c != 0; c = t->next_sibling[c])
            sum += t->width[c];
        t->width[idx] = sum;
    }
}
