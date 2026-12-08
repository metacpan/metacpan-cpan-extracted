#ifndef POLLFD_RBHASH_H
#define POLLFD_RBHASH_H

/* Generated on 2026-12-07T16:16:45Z by cpppp 0.005_901 using command
 * /usr/local/bin/cpppp pollfd_rbhash.cpppp \
       -o 'public=pollfd_rbhash.h' \
       -o pollfd_rbhash.c
 */

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
/* A setting that disables all the runtime sanity checks and safeguards */
#ifndef POLLFD_RBHASH_RUN_WITH_SCISSORS
#define POLLFD_RBHASH_RUN_WITH_SCISSORS 0
#endif

/* MAX_ELEMENTS is the largest capacity (and largest node_id) for a word size.
 * MAX_TREE_HEIGHT is the maximum number of nodes from root to leaf in any
 * correctly balanced tree of that many nodes.  The exact formula for the
 * maximum height (including root node) is floor(2*log2(N/2+1)) for a tree of
 * N nodes, which is 2*bits-4 when N is MAX_ELEMENTS.
 */
#define POLLFD_RBHASH_MAX_ELEMENTS_8       0x7F
#define POLLFD_RBHASH_MAX_TREE_HEIGHT_8      12
#define POLLFD_RBHASH_MAX_ELEMENTS_16    0x7FFF
#define POLLFD_RBHASH_MAX_TREE_HEIGHT_16     28

/* This macro tells you the word offset (treating rbhash as an array of words)
 * of the first hash bucket.
 */
#define POLLFD_RBHASH_TABLE_WORD_OFS(capacity) ( (size_t)(capacity)*2 + 2 )

/* This macro selects the word size (in bytes) needed to index 'capacity'
 * number of user elements.
 */
#define POLLFD_RBHASH_SIZEOF_WORD(capacity) ( (capacity) <= POLLFD_RBHASH_MAX_ELEMENTS_8? 1 : 2 )

/* This macro defines the total size (in bytes) of the rbhash storage
 * for a given number of elements and buckets.  This does not include
 * the user's elements themselves, since those are whatever size the
 * user wants them to be, and rbhash doesn't need to know.
 * The storage must be aligned for its word size, and zeroed before use.
 */
#define POLLFD_RBHASH_SIZEOF(capacity, buckets) ( \
           POLLFD_RBHASH_SIZEOF_WORD(capacity) \
           * ( POLLFD_RBHASH_TABLE_WORD_OFS(capacity) + (buckets) ) \
         )

/* Calculate the maximum capacity that could fit in a buffer of a specific
 * size, after subtracting your chosen hash table size.  'sizeof_useritem'
 * can be set to a nonzero value if you intend to allocate the rbhash on the
 * end of a vector of user data items sharing the same buffer.
 */
static inline size_t pollfd_rbhash_max_capacity_of_buffer(size_t sizeof_buf, size_t n_buckets, size_t sizeof_useritem) {
   size_t cap, best= 0;
   if (sizeof_buf / 1 >= n_buckets + 2) {
      cap= (sizeof_buf - (n_buckets + 2) * 1) / (sizeof_useritem + 2 * 1);
      if (cap > POLLFD_RBHASH_MAX_ELEMENTS_8) cap= POLLFD_RBHASH_MAX_ELEMENTS_8;
      if (cap > best) best= cap;
   }
   if (sizeof_buf / 2 >= n_buckets + 2) {
      cap= (sizeof_buf - (n_buckets + 2) * 2) / (sizeof_useritem + 2 * 2);
      if (cap > POLLFD_RBHASH_MAX_ELEMENTS_16) cap= POLLFD_RBHASH_MAX_ELEMENTS_16;
      if (cap > best) best= cap;
   }
   return best;
}

/* Most functions operate on a "path", which is an array of the node
 * references from the bucket (which is a reference to the tree root) down to
 * the indicated node.  More specifically, the integers in this list are the
 * word offsets within the rbhash of the word which refers to a node, where
 * that word is composed of a color in bit 0 and a node_id in the upper bits.
 * i.e. path->refs[0] will always be the offset of one of the hash buckets.
 * The color of the root node is always black.  In most cases, the path will
 * end with a non-sentinel node reference (a word greater than 0) but for
 * calling 'insert' the final reference is expected to point to the sentinel
 * and will be replaced by the newly inserted node.
 *
 * 'struct pollfd_rbhash_path' is the type every function takes, but it has no
 * storage for refs[].  Declare one of the sized unions below (or
 * pollfd_rbhash_path_max) and pass the address of its '.path' member. A sized path
 * holds MAX_TREE_HEIGHT+1 refs: the bucket, one per node of the tallest
 * possible tree, and the insertion point below its deepest leaf.
 *
 *    pollfd_rbhash_path_max p;
 *    POLLFD_RBHASH_PATH_INIT(p, rbhash, capacity, bucket_idx);
 *    node_id= pollfd_rbhash_find(&p.path, my_compare, my_key);
 */
struct pollfd_rbhash_path {
   void *rbhash;                /* the table this path refers to */
   uint8_t len, lim, wordsize;  /* refs in use, refs allocated, bytes per word */
   size_t refs[];
};
typedef struct pollfd_rbhash_path pollfd_rbhash_path;

typedef union pollfd_rbhash_path8 {
   struct pollfd_rbhash_path path;
   /* only reserves storage for path.refs[]; always access through .path */
   char storage[sizeof(struct pollfd_rbhash_path) + (POLLFD_RBHASH_MAX_TREE_HEIGHT_8 + 1) * sizeof(size_t)];
} pollfd_rbhash_path8;
typedef union pollfd_rbhash_path16 {
   struct pollfd_rbhash_path path;
   /* only reserves storage for path.refs[]; always access through .path */
   char storage[sizeof(struct pollfd_rbhash_path) + (POLLFD_RBHASH_MAX_TREE_HEIGHT_16 + 1) * sizeof(size_t)];
} pollfd_rbhash_path16;

/* A path large enough for any table this library was generated for */
typedef union pollfd_rbhash_path16 pollfd_rbhash_path_max;

/* Initialize a path to refer to a hash bucket of a table.  'lim' is the
 * number of refs[] allocated.  The PATH_INIT macro takes one of the sized
 * path unions (not a pointer) and supplies 'lim' for you.
 */
static inline void pollfd_rbhash_path_init(pollfd_rbhash_path *p, size_t lim, void *rbhash, size_t capacity, size_t bucket_idx) {
   p->rbhash= rbhash;
   p->wordsize= (uint8_t) POLLFD_RBHASH_SIZEOF_WORD(capacity);
   p->lim= (uint8_t) lim;
   p->len= 1;
   p->refs[0]= POLLFD_RBHASH_TABLE_WORD_OFS(capacity) + bucket_idx;
}
#define POLLFD_RBHASH_PATH_LIM(pathvar) \
   ( (sizeof(pathvar) - offsetof(struct pollfd_rbhash_path, refs)) / sizeof(size_t) )
#define POLLFD_RBHASH_PATH_INIT(pathvar, rbhash, capacity, bucket_idx) \
   pollfd_rbhash_path_init(&(pathvar).path, POLLFD_RBHASH_PATH_LIM(pathvar), rbhash, capacity, bucket_idx)

/* Resolve a path to a node using a comparison callback function.
 * The path must already be initialized to the root of the bucket selected by
 * the hash code.  The callback receives your 'compare_data' and a node_id.
 * Like strcmp, it should return less than zero if the search key sorts before
 * the key associated with the node_id, greater than zero if after, and zero
 * if the node_id corresponds to the search key.  It is up to the caller to
 * know what key is related to any given node_id.
 *
 * If a match is found, the path ends at that node, and this returns the
 * node_id.  If no match is found, this returns 0 and the path ends with the
 * reference (holding the sentinel) where the key would be inserted, so that
 * pollfd_rbhash_insert doesn't require any additional comparisons.
 *
 * On an invalid path or corrupt tree it aborts, or (with NDEBUG) returns 0
 * with path->len set to 0.
 */
extern size_t pollfd_rbhash_find(pollfd_rbhash_path *path, int (*compare_fn)(void *, size_t), void *compare_data);

/* Insert a node_id at the end of a path which points to the Sentinel.
 * The final ref will be updated to point to node_id, and then the tree
 * will be balanced according to the Red/Black algorithm.  The words of
 * node_id must be zero, as they are in a new table or after a delete.
 * The path is destroyed in the process and must not be used after this call.
 *
 * Returns the node_id on success, or 0 on an assertion failure if you
 * compiled with NDEBUG.
 */
extern size_t pollfd_rbhash_insert(pollfd_rbhash_path *path, size_t node_id);

/* Delete the node at the end of a path.  The path must end with a
 * non-Sentinel reference, and must be allocated to the maximum height of the
 * tree, because the node you want to delete might need to be replaced by a
 * node deeper in the tree.  The tree will be re-balanced using the Red/Black
 * algorithm.  The words of the deleted node are zeroed.
 * The path is destroyed in the process and must not be used after this call.
 *
 * Returns the deleted node_id on success, or 0 on an assertion failure if
 * you compiled with NDEBUG.
 */
extern size_t pollfd_rbhash_delete(pollfd_rbhash_path *path);

/* Given a path to old_node, replace that node of the tree with new_node_id,
 * which assumes the original's position and color within the tree.  This
 * must only be used when new_node's key sorts to the same position as
 * old_node's key (such as when you moved the element to a different slot of
 * your array).  The words of new_node_id must be zero.  The path remains
 * valid, and now ends at new_node_id.  The words of old_node are zeroed.
 * This is an O(1) operation.
 *
 * Returns the id of old_node, or 0 on an assertion failure if you compiled
 * with NDEBUG.
 */
extern size_t pollfd_rbhash_swap(pollfd_rbhash_path *path, size_t new_node_id);

/* Redirect a path which points to a node to the leftmost or rightmost
 * descendant of that node.  If the node has no child in that direction, the
 * path is unchanged.  Returns the node_id the path now ends at.
 */
extern size_t pollfd_rbhash_seek(pollfd_rbhash_path *path, bool rightmost);

/* Iterate through the nodes of the tree of a single bucket in key order,
 * updating 'path'.  'ofs' is the number of nodes to step rightward, where
 * negative numbers step to the left.  The path must point at a node.
 * Returns the node_id the path now ends at, or 0 if it ran out of nodes, in
 * which case the path is no longer valid (path->len is 0).
 */
extern size_t pollfd_rbhash_step(pollfd_rbhash_path *path, int ofs);

#endif /* POLLFD_RBHASH_H */
