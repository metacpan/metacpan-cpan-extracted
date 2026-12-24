#ifndef TREE_INDEX_H
#define TREE_INDEX_H

#ifdef __cplusplus
extern "C" {
#endif

#define TI_LIVE 0
#define TI_HELD 1       /* released, but still the parent of other rows */
#define TI_FREE 2

typedef struct {
    int capacity;
    int next_index;

    int *parent;
    int *first_child;
    int *last_child;
    int *next_sibling;
    int *prev_sibling;
    /* optional cached metrics with Tree::Simple semantics (leaf = 1),
       maintained by attach/remove once track_metrics is set */
    int *height;
    int *width;
    int track_metrics;
    /* released rows are reused */
    char *state;        /* TI_LIVE, TI_HELD or TI_FREE */
    int *freed;         /* stack of free rows */
    int nfreed;
} tree_index;

tree_index* tree_index_new();
void tree_index_free(tree_index* t);

int  tree_index_add_node(tree_index* t);
int  tree_index_valid(const tree_index* t, int idx);

void tree_index_parent(tree_index* t, int idx, int val);
int  tree_index_get_parent(tree_index* t, int idx);

void tree_index_first_child(tree_index* t, int idx, int val);
int  tree_index_get_first_child(tree_index* t, int idx);

void tree_index_last_child(tree_index* t, int idx, int val);
int  tree_index_get_last_child(tree_index* t, int idx);

void tree_index_next_sibling(tree_index* t, int idx, int val);
int  tree_index_get_next_sibling(tree_index* t, int idx);

void tree_index_prev_sibling(tree_index* t, int idx, int val);
int  tree_index_get_prev_sibling(tree_index* t, int idx);

int  tree_index_attach_child(tree_index* t, int pid, int idx, int pos);
void tree_index_remove_node(tree_index* t, int idx);

int tree_index_get_width(tree_index *t, int root_idx);
int tree_index_get_height(tree_index *t, int root_idx);
int tree_index_get_size(tree_index *t, int idx);

/* give a row back; with children it is kept until the last one has left */
void tree_index_release_node(tree_index *t, int idx);

/* recompute a cached metric of idx and its ancestors */
void tree_index_refit_height(tree_index *t, int idx);
void tree_index_refit_width(tree_index *t, int idx);

#ifdef __cplusplus
}
#endif

#endif
