/* These functions run in the watch thread, where aborting the whole perl
 * process would be worse than failing.  A failed sanity check makes the
 * function return 0, which the watch thread reports as a warning.
 */
#ifndef POLLFD_RBHASH_ASSERT
#define POLLFD_RBHASH_ASSERT(x) do { if (!(x)) return 0; } while (0)
#endif
#include "pollfd_rbhash.h"
#include <stdlib.h>
#include <string.h>
#include <assert.h>

#ifndef POLLFD_RBHASH_ASSERT
   /* The assertions of this library are fairly important since so much of the
    * implementation is exposed to the rest of the program, so only actually
    * remove the checks if RUN_WITH_SCISSORS is set.  With NDEBUG, a failed
    * check makes the function return 0 instead of aborting.
    */
   #if POLLFD_RBHASH_RUN_WITH_SCISSORS
      #define POLLFD_RBHASH_ASSERT(x) ((void)sizeof(x))
   #elif defined(NDEBUG)
      #define POLLFD_RBHASH_ASSERT(x) do { if (!(x)) return 0; } while (0)
   #else
      #define POLLFD_RBHASH_ASSERT(x) assert(x)
   #endif
#endif

static size_t pollfd_rbhash_insert_8(pollfd_rbhash_path *path, size_t node_id);
static size_t pollfd_rbhash_delete_8(pollfd_rbhash_path *path);
static size_t pollfd_rbhash_insert_16(pollfd_rbhash_path *path, size_t node_id);
static size_t pollfd_rbhash_delete_16(pollfd_rbhash_path *path);
#include <poll.h>

size_t pollfd_rbhash_find(pollfd_rbhash_path *path, int (*compare_fn)(void *, size_t), void *compare_data) {
   size_t node= 0, ref, idx= (size_t)path->len - 1, lim= path->lim;
   int cmp;
   POLLFD_RBHASH_ASSERT(0 < path->len && path->len <= path->lim);
   path->len= 0; /* invalid until the search completes */
   switch (path->wordsize) {
   case 1: {
         const uint8_t *rbhash= (const uint8_t*) path->rbhash;
         node= rbhash[path->refs[idx]] >> 1;
         while (node && (cmp= compare_fn(compare_data, node))) {
            ref= (node << 1) | (cmp > 0);
            ++idx;
            POLLFD_RBHASH_ASSERT(idx < lim); /* deeper than any valid tree */
            path->refs[idx]= ref;
            node= rbhash[ref] >> 1;
         }
      }
      break;
   case 2: {
         const uint16_t *rbhash= (const uint16_t*) path->rbhash;
         node= rbhash[path->refs[idx]] >> 1;
         while (node && (cmp= compare_fn(compare_data, node))) {
            ref= (node << 1) | (cmp > 0);
            ++idx;
            POLLFD_RBHASH_ASSERT(idx < lim); /* deeper than any valid tree */
            path->refs[idx]= ref;
            node= rbhash[ref] >> 1;
         }
      }
      break;
   default:
      POLLFD_RBHASH_ASSERT(0); /* invalid wordsize */
      return 0;
   }
   path->len= (uint8_t)(idx + 1);
   return node;
}

size_t pollfd_rbhash_seek(pollfd_rbhash_path *path, bool rightmost) {
   size_t idx= (size_t)path->len - 1, lim= path->lim, node= 0, next, ref, direction= rightmost? 1 : 0;
   POLLFD_RBHASH_ASSERT(0 < path->len && path->len <= path->lim);
   switch (path->wordsize) {
   case 1: {
         const uint8_t *rbhash= (const uint8_t*) path->rbhash;
         node= rbhash[path->refs[idx]] >> 1;
         POLLFD_RBHASH_ASSERT(node); /* path must point to a node */
         while ((next= rbhash[ref= (node << 1) | direction] >> 1)) {
            POLLFD_RBHASH_ASSERT(idx+1 < lim);
            path->refs[++idx]= ref;
            node= next;
         }
      }
      break;
   case 2: {
         const uint16_t *rbhash= (const uint16_t*) path->rbhash;
         node= rbhash[path->refs[idx]] >> 1;
         POLLFD_RBHASH_ASSERT(node); /* path must point to a node */
         while ((next= rbhash[ref= (node << 1) | direction] >> 1)) {
            POLLFD_RBHASH_ASSERT(idx+1 < lim);
            path->refs[++idx]= ref;
            node= next;
         }
      }
      break;
   default:
      POLLFD_RBHASH_ASSERT(0); /* invalid wordsize */
      return 0;
   }
   path->len= (uint8_t)(idx + 1);
   return node;
}

size_t pollfd_rbhash_step(pollfd_rbhash_path *path, int ofs) {
   size_t idx= (size_t)path->len - 1, lim= path->lim, node= 0, next, ref, from;
   size_t direction= ofs > 0? 1 : 0;
   unsigned count= ofs > 0? (unsigned) ofs : 0u - (unsigned) ofs;
   POLLFD_RBHASH_ASSERT(0 < path->len && path->len <= path->lim);
   switch (path->wordsize) {
   case 1: {
         const uint8_t *rbhash= (const uint8_t*) path->rbhash;
         node= rbhash[path->refs[idx]] >> 1;
         POLLFD_RBHASH_ASSERT(node); /* path must point to a node */
         while (count--) {
            /* Is there a child node in the requested direction? */
            if ((next= rbhash[ref= (node << 1) | direction] >> 1)) {
               POLLFD_RBHASH_ASSERT(idx+1 < lim);
               path->refs[++idx]= ref;
               node= next;
               /* then the next node in sequence is its furthest descendant
                * in the opposite direction */
               while ((next= rbhash[ref= (node << 1) | (direction^1)] >> 1)) {
                  POLLFD_RBHASH_ASSERT(idx+1 < lim);
                  path->refs[++idx]= ref;
                  node= next;
               }
            }
            /* else backtrack to the first ancestor reached from the opposite
             * direction.  A ref to a left child is even and a ref to a right
             * child is odd.  refs[0] is the bucket, which has no parent. */
            else {
               do {
                  if (!idx) {
                     path->len= 0;
                     return 0;
                  }
                  from= path->refs[idx--] & 1;
               } while (from == direction);
               node= rbhash[path->refs[idx]] >> 1;
            }
         }
      }
      break;
   case 2: {
         const uint16_t *rbhash= (const uint16_t*) path->rbhash;
         node= rbhash[path->refs[idx]] >> 1;
         POLLFD_RBHASH_ASSERT(node); /* path must point to a node */
         while (count--) {
            /* Is there a child node in the requested direction? */
            if ((next= rbhash[ref= (node << 1) | direction] >> 1)) {
               POLLFD_RBHASH_ASSERT(idx+1 < lim);
               path->refs[++idx]= ref;
               node= next;
               /* then the next node in sequence is its furthest descendant
                * in the opposite direction */
               while ((next= rbhash[ref= (node << 1) | (direction^1)] >> 1)) {
                  POLLFD_RBHASH_ASSERT(idx+1 < lim);
                  path->refs[++idx]= ref;
                  node= next;
               }
            }
            /* else backtrack to the first ancestor reached from the opposite
             * direction.  A ref to a left child is even and a ref to a right
             * child is odd.  refs[0] is the bucket, which has no parent. */
            else {
               do {
                  if (!idx) {
                     path->len= 0;
                     return 0;
                  }
                  from= path->refs[idx--] & 1;
               } while (from == direction);
               node= rbhash[path->refs[idx]] >> 1;
            }
         }
      }
      break;
   default:
      POLLFD_RBHASH_ASSERT(0); /* invalid wordsize */
      return 0;
   }
   path->len= (uint8_t)(idx + 1);
   return node;
}

size_t pollfd_rbhash_swap(pollfd_rbhash_path *path, size_t new_node_id) {
   size_t ref, prev;
   POLLFD_RBHASH_ASSERT(0 < path->len && path->len <= path->lim);
   /* new_node_id must be a real node, located below the hash buckets */
   POLLFD_RBHASH_ASSERT(new_node_id > 0 && ((new_node_id << 1) | 1) < path->refs[0]);
   ref= path->refs[path->len-1];
   switch (path->wordsize) {
   case 1: {
         uint8_t *rbhash= (uint8_t*) path->rbhash;
         prev= rbhash[ref];
         /* path must point to a node */
         POLLFD_RBHASH_ASSERT(prev > 1);
         if ((prev >> 1) == new_node_id)
            return new_node_id;
         /* It is an error if new_node_id is not already zeroed */
         POLLFD_RBHASH_ASSERT(rbhash[new_node_id << 1] == 0 && rbhash[(new_node_id << 1) | 1] == 0);
         /* Swap the references, preserving color */
         rbhash[ref]= (uint8_t)((new_node_id << 1) | (prev & 1));
         rbhash[new_node_id << 1]= rbhash[prev >> 1 << 1];
         rbhash[(new_node_id << 1) | 1]= rbhash[prev | 1];
         /* and clear out the 'prev' before returning it */
         rbhash[prev >> 1 << 1]= 0;
         rbhash[prev | 1]= 0;
         return prev >> 1;
      }
   case 2: {
         uint16_t *rbhash= (uint16_t*) path->rbhash;
         prev= rbhash[ref];
         /* path must point to a node */
         POLLFD_RBHASH_ASSERT(prev > 1);
         if ((prev >> 1) == new_node_id)
            return new_node_id;
         /* It is an error if new_node_id is not already zeroed */
         POLLFD_RBHASH_ASSERT(rbhash[new_node_id << 1] == 0 && rbhash[(new_node_id << 1) | 1] == 0);
         /* Swap the references, preserving color */
         rbhash[ref]= (uint16_t)((new_node_id << 1) | (prev & 1));
         rbhash[new_node_id << 1]= rbhash[prev >> 1 << 1];
         rbhash[(new_node_id << 1) | 1]= rbhash[prev | 1];
         /* and clear out the 'prev' before returning it */
         rbhash[prev >> 1 << 1]= 0;
         rbhash[prev | 1]= 0;
         return prev >> 1;
      }
   default:
      POLLFD_RBHASH_ASSERT(0); /* invalid wordsize */
   }
   return 0;
}

size_t pollfd_rbhash_insert(pollfd_rbhash_path *path, size_t node_id) {
   switch (path->wordsize) {
   case 1: return pollfd_rbhash_insert_8(path, node_id);
   case 2: return pollfd_rbhash_insert_16(path, node_id);
   default:
      POLLFD_RBHASH_ASSERT(0); /* invalid wordsize */
   }
   return 0;
}

size_t pollfd_rbhash_delete(pollfd_rbhash_path *path) {
   switch (path->wordsize) {
   case 1: return pollfd_rbhash_delete_8(path);
   case 2: return pollfd_rbhash_delete_16(path);
   default:
      POLLFD_RBHASH_ASSERT(0); /* invalid wordsize */
   }
   return 0;
}

/*
Legend for deciphering crazy bitwise operations below:
  X_ref            - the index within the rbhash array which holds X
  X= rbhash[X_ref] - an integer of ((node_id << 1) | red)
i.e. if pos is like a pointer with embedded color information,
pos_ref is like a pointer to that pointer.
  X & 1            - 1 = red, 0 = black
  X >> 1           - the node_id X is pointing to
If X_ref is from a tree node (true for all path->refs[i > 0]) then
the location of the ref also indicates which node it belongs to,
by virtue of nodes being located at rbhash[node_id*2].
  X_ref >> 1       - the node_id of the parent of X
  X_ref & 1        - true if X is the right-subtree of its parent
  X_ref ^ 1        - a ref to the sibling of X
  X | 1            - the ref to X's node_id's right subtree
  X >> 1 << 1      - the ref to X's node_id's left subtree
  (X|1) ^ 1        - same, maybe optimized if (X|1) is already in a register
  X ^ 1            - a shortcut for one of the above when the color is known
Note that every X_ref must be held in a size_t, never in a table word: the
refs of tree nodes fit in a word, but the ref of a hash bucket might not.
*/
static size_t pollfd_rbhash_insert_8(pollfd_rbhash_path *path, size_t node_id) {
   uint8_t *rbhash= (uint8_t*) path->rbhash;
   int p_i= path->len - 1;
   /* Empty paths or paths ending with a non-Sentinel reference are invalid. */
   POLLFD_RBHASH_ASSERT(0 < path->len && path->len <= path->lim);
   POLLFD_RBHASH_ASSERT(rbhash[path->refs[p_i]] == 0);
   /* node_id must be a real node located below the hash buckets, and unused */
   POLLFD_RBHASH_ASSERT(node_id > 0 && ((node_id << 1) | 1) < path->refs[0]);
   POLLFD_RBHASH_ASSERT(rbhash[node_id << 1] == 0 && rbhash[(node_id << 1) | 1] == 0);
   /* Add new_node to the final parent-ref of the path.
    * If p_i is 0, this will be altering the hash bucket. */
   rbhash[path->refs[p_i--]]= (uint8_t)((node_id << 1) | 1); /* and make it red */
   /* 'pos' will be the parent node of that. */
   while (p_i > 0) {
      size_t pos_ref= path->refs[p_i--];
      size_t parent_ref= path->refs[p_i];
      uint8_t pos= rbhash[pos_ref];
      /* if current is a black node, no rotations needed */
      if (!(pos & 1))
         break;
      /* pos is red, its new child is red, and parent will be black.
       * if the sibling is also red, we can pull down the color black from the parent
       * if not, need a rotation. */
      if (!(rbhash[pos_ref^1]&1)) {
         /* Sibling is black, need a rotation
          * if the imbalanced child (red node) is on the same side as the parent,
          *  need to rotate those lower nodes to the opposite side in preparation
          *  for the rotation.
          * e.g. if pos_ref is leftward (even) and pos's rightward child (odd) is the red one... */
         size_t child_ref= pos ^ (pos_ref&1);
         uint8_t child= rbhash[child_ref];
         if (child&1) {
            /* rotate pos toward [side] so parent's [side] now points to pos's [otherside]
             * set pos's child-ref to child's [otherside] ref */
            size_t near_grandchild_ref= child ^ (child_ref&1);
            rbhash[child_ref]= rbhash[near_grandchild_ref];
            /* set child's [side] to pos */
            rbhash[near_grandchild_ref]= pos;
            pos= child; /* keep pos as a red node, soon to become black */
            rbhash[pos_ref]= child;
            /* parent's [side] has not been updated here, but is about to become 'child' */
            child_ref= near_grandchild_ref^1;
            child= rbhash[child_ref];
         }
         /* Now we can rotate toward parent to balance the tree. */
         rbhash[pos_ref]= child;
         rbhash[child_ref]= (uint8_t)(pos_ref|1); /* = parent, colored red.  simplification of ((pos_ref>>1)<<1)|1 */
         rbhash[parent_ref]= pos^1; /* also make pos black */
         /* rotation finished, exit. */
         break;
      }
      rbhash[pos_ref^1] ^= 1;     /* toggle color of sibling */
      rbhash[pos_ref]= pos^1;     /* toggle color of pos */
      rbhash[parent_ref] ^= 1;    /* toggle color of parent */
      /* Now pos is black.
       * Jump twice up the tree so that once again, pos has one red child. */
      p_i--;
   }
   /* Root of tree is always black */
   if (rbhash[path->refs[0]] & 1)
      rbhash[path->refs[0]] ^= 1;
   /* Path is no longer valid, because rotations may have destroyed it. */
   path->len= 0;
   return node_id;
}

static size_t pollfd_rbhash_delete_8(pollfd_rbhash_path *path) {
   uint8_t *rbhash= (uint8_t*) path->rbhash;
   uint8_t pos, ch1, ch2, sibling;
   int p_i= path->len-1, p_lim= path->lim;
   size_t *parent_refs= path->refs, ref, pos_ref;
   /* Path should be at least 1 element (the bucket root ref) */
   POLLFD_RBHASH_ASSERT(0 < path->len && path->len <= path->lim);
   /* Read the final ref to find 'pos_ref' and 'pos' */
   pos_ref= parent_refs[p_i];
   pos= rbhash[pos_ref];
   /* Path must point to a non-sentinel node */
   POLLFD_RBHASH_ASSERT(pos > 1);
   /* If pos has children, find a leaf to swap with.
    * Then delete this node in the leaf's position.
    * Note that normal red/black would delete the element first, then swap, but if we do that
    * a rotation could change the path->refs putting the node-to-delete somwhere else. */
   ch1= rbhash[pos], ch2= rbhash[pos ^ 1];
   if (ch1 || ch2) {
      if (ch1 && ch2) {
         int orig_p_i= p_i;
         uint8_t alt= pos, alt2;
         /* Descend one level to the left.
          * The path should always have room for this additional reference if it
          * was allocated to max-tree-height and the tree is actually balanced. */
         ++p_i;
         POLLFD_RBHASH_ASSERT(p_i < p_lim);
         parent_refs[p_i]= ref= (pos >> 1 << 1); /* go left */
         alt= rbhash[ref]; /* either ch1 or ch2, but now we know it's the left one */
         /* descend as many levels as possible to the right */
         while ((alt= rbhash[ref= alt | 1])) {
            ++p_i;
            POLLFD_RBHASH_ASSERT(p_i < p_lim);
            parent_refs[p_i]= ref;
         }
         /* 'alt' is the node we swap with. */
         alt= rbhash[parent_refs[p_i]];
         /* is there one to the left? */
         if ((alt2= rbhash[(alt >> 1 << 1)])) {
            POLLFD_RBHASH_ASSERT(alt2 & 1);
            /* it is required to be a red leaf, so replace alt with it */
            rbhash[parent_refs[p_i]]= alt2 ^ 1;
            rbhash[alt2]= 0;
            rbhash[alt2 ^ 1]= 0;
            /* Now substitute this for pos and we're done. */
            rbhash[alt | 1]= rbhash[pos | 1];
            rbhash[(alt | 1) ^ 1]= rbhash[(pos | 1) ^ 1];
            rbhash[pos_ref]= (alt >> 1 << 1) | (pos & 1); /* preserve color of pos */
            goto done;
         }
         else {
            /* swap colors of alt and pos */
            alt ^= pos & 1;
            pos ^= alt & 1;
            alt ^= pos & 1;
            rbhash[alt | 1]= rbhash[pos | 1];             /* copy right */
            rbhash[(alt | 1) ^ 1]= rbhash[(pos | 1) ^ 1]; /* copy left */
            rbhash[pos_ref]= alt;
            /* the parent ref at orig_p_i+1 just changed address, so update that
             * (and this affects the next line if alt was a child of pos) */
            parent_refs[orig_p_i + 1]= (alt >> 1 << 1); /* was left branch at that point */
            pos_ref= parent_refs[p_i];
         }
      }
      else {
         /* Node is black with one child.  Swap with it. */
         rbhash[pos_ref]= ((ch1 | ch2) >> 1 << 1); /* and make it black */
         goto done;
      }
   }
   /* Remove it. */
   rbhash[pos_ref]= 0;
   /* It was a black node with no children.  Now it gets interesting. */
   if (!(pos & 1) && p_i > 0) {
      /* The tree must have the same number of black nodes along any path from root
       * to leaf.  We want to remove a black node, disrupting the number of black
       * nodes along the path from the root to the current leaf.  To correct this,
       * we must either reduce all other paths, or add a black node to the current
       * path.
       * Loop until the current node is red, or until we get to the root node.
       * (if pos was the root, p_i is 0, the tree is now empty, and pos_ref is a
       *  hash bucket which has no sibling) */
      sibling= rbhash[pos_ref ^ 1];
      --p_i; /* p_i is now the index of the ref to the parent */
      while (p_i >= 0) {
         size_t near_nephew_ref;
         uint8_t near_nephew;
         /* If the sibling is red, we are unable to reduce the number of black
          *  nodes in the sibling tree, and we can't increase the number of black
          *  nodes in our tree..  Thus we must do a rotation from the sibling
          *  tree to our tree to give us some extra (red) nodes to play with.
          * This is Case 1 from the text */
         if (sibling & 1) {
            /* Node is black and sibling is red. Get ref to sibling's near subtree */
            near_nephew_ref= (sibling ^ 1) | (pos_ref & 1);
            /* sibling is new parent, and now black. */
            rbhash[parent_refs[p_i]]= sibling ^ 1;
            /* move sibling's child under parent, becoming new sibling (which is black) */
            sibling= rbhash[near_nephew_ref];
            rbhash[pos_ref ^ 1]= sibling;
            rbhash[near_nephew_ref]= (uint8_t)(pos_ref | 1); /* former sibling sameside tree = parent, now red */
            ++p_i;
            POLLFD_RBHASH_ASSERT(p_i < p_lim);
            parent_refs[p_i] = near_nephew_ref; /* insert new parent into list */
         }
         /* sibling will be black here */

         /* If the sibling is black and both children are black, we have to
          *  reduce the black node count in the sibling's tree to match ours.
          * This is Case 2a from the text. */
         near_nephew_ref= sibling | (pos_ref & 1);
         near_nephew= rbhash[near_nephew_ref];
         if (!((near_nephew|rbhash[near_nephew_ref ^ 1]) & 1)) {
            POLLFD_RBHASH_ASSERT(sibling > 1);
            rbhash[pos_ref ^ 1] |= 1; /* change sibling to red */
            /* Now we move one level up the tree to continue fixing the other branches */
            if (p_i < 1)
               break;
            pos_ref= parent_refs[p_i--];
            if (rbhash[pos_ref] & 1) {
               /* Now, make the current node black (to fulfill Case 2b) */
               rbhash[pos_ref] ^= 1;
               break;
            }
            sibling= rbhash[pos_ref ^ 1];
         }
         else {
            /* sibling will be black with 1 or 2 red children here */

            /* If one of the sibling's children are red, we again can't make the
             *  sibling red to balance the tree at the parent, so we have to do a
             *  rotation.  If the "near" nephew is red and the "far" nephew is
             *  black, we need to rotate that tree away before rotating the
             *  parent toward.
             * After doing a rotation and rearranging a few colors, the effect is
             *  that we maintain the same number of black nodes per path on the far
             *  side of the parent, and we gain a black node on the current side,
             *  so we are done. */
            if (near_nephew & 1) {
               /* Case 3 from the text, double rotation */
               size_t tmp_ref= near_nephew ^ (pos_ref & 1); /* near nephew's far child */
               rbhash[near_nephew_ref]= rbhash[tmp_ref];
               rbhash[pos_ref ^ 1]= near_nephew;
               rbhash[tmp_ref]= sibling;
               sibling= near_nephew ^ 1; /* make it black */
               near_nephew_ref= sibling | (pos_ref & 1);
            }
            else
               rbhash[near_nephew_ref ^ 1] ^= 1; /* far nephew becomes black */
            /* now Case 4 from the text */
            POLLFD_RBHASH_ASSERT(sibling > 1);
            rbhash[pos_ref ^ 1]= rbhash[near_nephew_ref];
            /* parent becomes black, balancing current path */
            rbhash[near_nephew_ref]= (uint8_t) (pos_ref >> 1 << 1);
            /* Sibling assumes parent's color and position */
            rbhash[parent_refs[p_i]]= sibling | (rbhash[parent_refs[p_i]] & 1);
            break;
         }
      }
   }
   done:
   /* Ensure root-ref is black */
   if (rbhash[parent_refs[0]] & 1)
      rbhash[parent_refs[0]] ^= 1;
   /* clean the 'pos' node for future use */
   rbhash[pos]= 0;
   rbhash[pos ^ 1]= 0;
   /* Path is no longer valid, because rotations may have destroyed it. */
   path->len= 0;
   return pos >> 1;
}
static size_t pollfd_rbhash_insert_16(pollfd_rbhash_path *path, size_t node_id) {
   uint16_t *rbhash= (uint16_t*) path->rbhash;
   int p_i= path->len - 1;
   /* Empty paths or paths ending with a non-Sentinel reference are invalid. */
   POLLFD_RBHASH_ASSERT(0 < path->len && path->len <= path->lim);
   POLLFD_RBHASH_ASSERT(rbhash[path->refs[p_i]] == 0);
   /* node_id must be a real node located below the hash buckets, and unused */
   POLLFD_RBHASH_ASSERT(node_id > 0 && ((node_id << 1) | 1) < path->refs[0]);
   POLLFD_RBHASH_ASSERT(rbhash[node_id << 1] == 0 && rbhash[(node_id << 1) | 1] == 0);
   /* Add new_node to the final parent-ref of the path.
    * If p_i is 0, this will be altering the hash bucket. */
   rbhash[path->refs[p_i--]]= (uint16_t)((node_id << 1) | 1); /* and make it red */
   /* 'pos' will be the parent node of that. */
   while (p_i > 0) {
      size_t pos_ref= path->refs[p_i--];
      size_t parent_ref= path->refs[p_i];
      uint16_t pos= rbhash[pos_ref];
      /* if current is a black node, no rotations needed */
      if (!(pos & 1))
         break;
      /* pos is red, its new child is red, and parent will be black.
       * if the sibling is also red, we can pull down the color black from the parent
       * if not, need a rotation. */
      if (!(rbhash[pos_ref^1]&1)) {
         /* Sibling is black, need a rotation
          * if the imbalanced child (red node) is on the same side as the parent,
          *  need to rotate those lower nodes to the opposite side in preparation
          *  for the rotation.
          * e.g. if pos_ref is leftward (even) and pos's rightward child (odd) is the red one... */
         size_t child_ref= pos ^ (pos_ref&1);
         uint16_t child= rbhash[child_ref];
         if (child&1) {
            /* rotate pos toward [side] so parent's [side] now points to pos's [otherside]
             * set pos's child-ref to child's [otherside] ref */
            size_t near_grandchild_ref= child ^ (child_ref&1);
            rbhash[child_ref]= rbhash[near_grandchild_ref];
            /* set child's [side] to pos */
            rbhash[near_grandchild_ref]= pos;
            pos= child; /* keep pos as a red node, soon to become black */
            rbhash[pos_ref]= child;
            /* parent's [side] has not been updated here, but is about to become 'child' */
            child_ref= near_grandchild_ref^1;
            child= rbhash[child_ref];
         }
         /* Now we can rotate toward parent to balance the tree. */
         rbhash[pos_ref]= child;
         rbhash[child_ref]= (uint16_t)(pos_ref|1); /* = parent, colored red. simplification of ((pos_ref>>1)<<1)|1 */
         rbhash[parent_ref]= pos^1; /* also make pos black */
         /* rotation finished, exit. */
         break;
      }
      rbhash[pos_ref^1] ^= 1;     /* toggle color of sibling */
      rbhash[pos_ref]= pos^1;     /* toggle color of pos */
      rbhash[parent_ref] ^= 1;    /* toggle color of parent */
      /* Now pos is black.
       * Jump twice up the tree so that once again, pos has one red child. */
      p_i--;
   }
   /* Root of tree is always black */
   if (rbhash[path->refs[0]] & 1)
      rbhash[path->refs[0]] ^= 1;
   /* Path is no longer valid, because rotations may have destroyed it. */
   path->len= 0;
   return node_id;
}

static size_t pollfd_rbhash_delete_16(pollfd_rbhash_path *path) {
   uint16_t *rbhash= (uint16_t*) path->rbhash;
   uint16_t pos, ch1, ch2, sibling;
   int p_i= path->len-1, p_lim= path->lim;
   size_t *parent_refs= path->refs, ref, pos_ref;
   /* Path should be at least 1 element (the bucket root ref) */
   POLLFD_RBHASH_ASSERT(0 < path->len && path->len <= path->lim);
   /* Read the final ref to find 'pos_ref' and 'pos' */
   pos_ref= parent_refs[p_i];
   pos= rbhash[pos_ref];
   /* Path must point to a non-sentinel node */
   POLLFD_RBHASH_ASSERT(pos > 1);
   /* If pos has children, find a leaf to swap with.
    * Then delete this node in the leaf's position.
    * Note that normal red/black would delete the element first, then swap, but if we do that
    * a rotation could change the path->refs putting the node-to-delete somwhere else. */
   ch1= rbhash[pos], ch2= rbhash[pos ^ 1];
   if (ch1 || ch2) {
      if (ch1 && ch2) {
         int orig_p_i= p_i;
         uint16_t alt= pos, alt2;
         /* Descend one level to the left.
          * The path should always have room for this additional reference if it
          * was allocated to max-tree-height and the tree is actually balanced. */
         ++p_i;
         POLLFD_RBHASH_ASSERT(p_i < p_lim);
         parent_refs[p_i]= ref= (pos >> 1 << 1); /* go left */
         alt= rbhash[ref]; /* either ch1 or ch2, but now we know it's the left one */
         /* descend as many levels as possible to the right */
         while ((alt= rbhash[ref= alt | 1])) {
            ++p_i;
            POLLFD_RBHASH_ASSERT(p_i < p_lim);
            parent_refs[p_i]= ref;
         }
         /* 'alt' is the node we swap with. */
         alt= rbhash[parent_refs[p_i]];
         /* is there one to the left? */
         if ((alt2= rbhash[(alt >> 1 << 1)])) {
            POLLFD_RBHASH_ASSERT(alt2 & 1);
            /* it is required to be a red leaf, so replace alt with it */
            rbhash[parent_refs[p_i]]= alt2 ^ 1;
            rbhash[alt2]= 0;
            rbhash[alt2 ^ 1]= 0;
            /* Now substitute this for pos and we're done. */
            rbhash[alt | 1]= rbhash[pos | 1];
            rbhash[(alt | 1) ^ 1]= rbhash[(pos | 1) ^ 1];
            rbhash[pos_ref]= (alt >> 1 << 1) | (pos & 1); /* preserve color of pos */
            goto done;
         }
         else {
            /* swap colors of alt and pos */
            alt ^= pos & 1;
            pos ^= alt & 1;
            alt ^= pos & 1;
            rbhash[alt | 1]= rbhash[pos | 1];             /* copy right */
            rbhash[(alt | 1) ^ 1]= rbhash[(pos | 1) ^ 1]; /* copy left */
            rbhash[pos_ref]= alt;
            /* the parent ref at orig_p_i+1 just changed address, so update that
             * (and this affects the next line if alt was a child of pos) */
            parent_refs[orig_p_i + 1]= (alt >> 1 << 1); /* was left branch at that point */
            pos_ref= parent_refs[p_i];
         }
      }
      else {
         /* Node is black with one child.  Swap with it. */
         rbhash[pos_ref]= ((ch1 | ch2) >> 1 << 1); /* and make it black */
         goto done;
      }
   }
   /* Remove it. */
   rbhash[pos_ref]= 0;
   /* It was a black node with no children.  Now it gets interesting. */
   if (!(pos & 1) && p_i > 0) {
      /* The tree must have the same number of black nodes along any path from root
       * to leaf.  We want to remove a black node, disrupting the number of black
       * nodes along the path from the root to the current leaf.  To correct this,
       * we must either reduce all other paths, or add a black node to the current
       * path.
       * Loop until the current node is red, or until we get to the root node.
       * (if pos was the root, p_i is 0, the tree is now empty, and pos_ref is a
       *  hash bucket which has no sibling) */
      sibling= rbhash[pos_ref ^ 1];
      --p_i; /* p_i is now the index of the ref to the parent */
      while (p_i >= 0) {
         size_t near_nephew_ref;
         uint16_t near_nephew;
         /* If the sibling is red, we are unable to reduce the number of black
          *  nodes in the sibling tree, and we can't increase the number of black
          *  nodes in our tree..  Thus we must do a rotation from the sibling
          *  tree to our tree to give us some extra (red) nodes to play with.
          * This is Case 1 from the text */
         if (sibling & 1) {
            /* Node is black and sibling is red. Get ref to sibling's near subtree */
            near_nephew_ref= (sibling ^ 1) | (pos_ref & 1);
            /* sibling is new parent, and now black. */
            rbhash[parent_refs[p_i]]= sibling ^ 1;
            /* move sibling's child under parent, becoming new sibling (which is black) */
            sibling= rbhash[near_nephew_ref];
            rbhash[pos_ref ^ 1]= sibling;
            rbhash[near_nephew_ref]= (uint16_t)(pos_ref | 1); /* former sibling sameside tree = parent, now red */
            ++p_i;
            POLLFD_RBHASH_ASSERT(p_i < p_lim);
            parent_refs[p_i] = near_nephew_ref; /* insert new parent into list */
         }
         /* sibling will be black here */

         /* If the sibling is black and both children are black, we have to
          *  reduce the black node count in the sibling's tree to match ours.
          * This is Case 2a from the text. */
         near_nephew_ref= sibling | (pos_ref & 1);
         near_nephew= rbhash[near_nephew_ref];
         if (!((near_nephew|rbhash[near_nephew_ref ^ 1]) & 1)) {
            POLLFD_RBHASH_ASSERT(sibling > 1);
            rbhash[pos_ref ^ 1] |= 1; /* change sibling to red */
            /* Now we move one level up the tree to continue fixing the other branches */
            if (p_i < 1)
               break;
            pos_ref= parent_refs[p_i--];
            if (rbhash[pos_ref] & 1) {
               /* Now, make the current node black (to fulfill Case 2b) */
               rbhash[pos_ref] ^= 1;
               break;
            }
            sibling= rbhash[pos_ref ^ 1];
         }
         else {
            /* sibling will be black with 1 or 2 red children here */

            /* If one of the sibling's children are red, we again can't make the
             *  sibling red to balance the tree at the parent, so we have to do a
             *  rotation.  If the "near" nephew is red and the "far" nephew is
             *  black, we need to rotate that tree away before rotating the
             *  parent toward.
             * After doing a rotation and rearranging a few colors, the effect is
             *  that we maintain the same number of black nodes per path on the far
             *  side of the parent, and we gain a black node on the current side,
             *  so we are done. */
            if (near_nephew & 1) {
               /* Case 3 from the text, double rotation */
               size_t tmp_ref= near_nephew ^ (pos_ref & 1); /* near nephew's far child */
               rbhash[near_nephew_ref]= rbhash[tmp_ref];
               rbhash[pos_ref ^ 1]= near_nephew;
               rbhash[tmp_ref]= sibling;
               sibling= near_nephew ^ 1; /* make it black */
               near_nephew_ref= sibling | (pos_ref & 1);
            }
            else
               rbhash[near_nephew_ref ^ 1] ^= 1; /* far nephew becomes black */
            /* now Case 4 from the text */
            POLLFD_RBHASH_ASSERT(sibling > 1);
            rbhash[pos_ref ^ 1]= rbhash[near_nephew_ref];
            /* parent becomes black, balancing current path */
            rbhash[near_nephew_ref]= (uint16_t) (pos_ref >> 1 << 1);
            /* Sibling assumes parent's color and position */
            rbhash[parent_refs[p_i]]= sibling | (rbhash[parent_refs[p_i]] & 1);
            break;
         }
      }
   }
   done:
   /* Ensure root-ref is black */
   if (rbhash[parent_refs[0]] & 1)
      rbhash[parent_refs[0]] ^= 1;
   /* clean the 'pos' node for future use */
   rbhash[pos]= 0;
   rbhash[pos ^ 1]= 0;
   /* Path is no longer valid, because rotations may have destroyed it. */
   path->len= 0;
   return pos >> 1;
}
/* Find the element of the poll set which has this file descriptor, or else
 * add 'new_node_id' (the 1-based index of an unused element, which the caller
 * then initializes) to the index for this file descriptor.
 * 'rbhash' must point to the end of an array of 'capacity' struct pollfd.
 * Returns the node_id (index + 1) of the existing or new element, or 0 if the
 * rbhash is corrupt.
 */
static size_t pollfd_rbhash_insert_fd(void *rbhash, size_t capacity, size_t new_node_id, size_t bucket_idx, int fd) {
   const struct pollfd *pollset= ((const struct pollfd*) rbhash) - capacity;
   size_t node_id;
   {
      pollfd_rbhash_path_max pollfd_rbhash_p;
      {
         void *pollfd_rbhash_tbl= rbhash;
         size_t pollfd_rbhash_cap= capacity, pollfd_rbhash_ref, pollfd_rbhash_i= 0;
         int pollfd_rbhash_cmp;
         pollfd_rbhash_p.path.lim= (uint8_t) POLLFD_RBHASH_PATH_LIM(pollfd_rbhash_p);
         size_t pollfd_rbhash_lim= pollfd_rbhash_p.path.lim;
         (void) pollfd_rbhash_lim;
         pollfd_rbhash_p.path.rbhash= pollfd_rbhash_tbl;
         pollfd_rbhash_p.path.len= 0;
         node_id= 0;
         if (pollfd_rbhash_cap <= POLLFD_RBHASH_MAX_ELEMENTS_8) {
            const uint8_t *pollfd_rbhash_w= (const uint8_t *) pollfd_rbhash_tbl;
            pollfd_rbhash_ref= POLLFD_RBHASH_TABLE_WORD_OFS(pollfd_rbhash_cap) + (bucket_idx);
            pollfd_rbhash_p.path.wordsize= 1;
            pollfd_rbhash_p.path.refs[0]= pollfd_rbhash_ref;
            node_id= pollfd_rbhash_w[pollfd_rbhash_ref] >> 1;
            while (node_id) {
               if (!(pollfd_rbhash_cmp= (fd < pollset[node_id-1].fd? -1 : fd > pollset[node_id-1].fd)))
                  break;
               pollfd_rbhash_ref= (node_id << 1) | (pollfd_rbhash_cmp > 0);
               ++pollfd_rbhash_i;
               #if !POLLFD_RBHASH_RUN_WITH_SCISSORS
               if (pollfd_rbhash_i >= pollfd_rbhash_lim) { /* deeper than any valid tree */
                  node_id= 0;
                  pollfd_rbhash_i= (size_t) -1;
                  break;
               }
               #endif
               pollfd_rbhash_p.path.refs[pollfd_rbhash_i]= pollfd_rbhash_ref;
               node_id= pollfd_rbhash_w[pollfd_rbhash_ref] >> 1;
            }
            pollfd_rbhash_p.path.len= (uint8_t)(pollfd_rbhash_i + 1);
         }
         else if (pollfd_rbhash_cap <= POLLFD_RBHASH_MAX_ELEMENTS_16) {
            const uint16_t *pollfd_rbhash_w= (const uint16_t *) pollfd_rbhash_tbl;
            pollfd_rbhash_ref= POLLFD_RBHASH_TABLE_WORD_OFS(pollfd_rbhash_cap) + (bucket_idx);
            pollfd_rbhash_p.path.wordsize= 2;
            pollfd_rbhash_p.path.refs[0]= pollfd_rbhash_ref;
            node_id= pollfd_rbhash_w[pollfd_rbhash_ref] >> 1;
            while (node_id) {
               if (!(pollfd_rbhash_cmp= (fd < pollset[node_id-1].fd? -1 : fd > pollset[node_id-1].fd)))
                  break;
               pollfd_rbhash_ref= (node_id << 1) | (pollfd_rbhash_cmp > 0);
               ++pollfd_rbhash_i;
               #if !POLLFD_RBHASH_RUN_WITH_SCISSORS
               if (pollfd_rbhash_i >= pollfd_rbhash_lim) { /* deeper than any valid tree */
                  node_id= 0;
                  pollfd_rbhash_i= (size_t) -1;
                  break;
               }
               #endif
               pollfd_rbhash_p.path.refs[pollfd_rbhash_i]= pollfd_rbhash_ref;
               node_id= pollfd_rbhash_w[pollfd_rbhash_ref] >> 1;
            }
            pollfd_rbhash_p.path.len= (uint8_t)(pollfd_rbhash_i + 1);
         }
      }
      if (!node_id && pollfd_rbhash_p.path.len)
         node_id= pollfd_rbhash_insert(&pollfd_rbhash_p.path, new_node_id);
   }
   return node_id;
}

/* Find the element of the poll set which has this file descriptor.
 * Returns its node_id (index + 1), or 0 if there is none.
 */
static size_t pollfd_rbhash_find_fd(void *rbhash, size_t capacity, size_t bucket_idx, int fd) {
   const struct pollfd *pollset= ((const struct pollfd*) rbhash) - capacity;
   size_t node_id;
   {
      void *pollfd_rbhash_tbl= rbhash;
      size_t pollfd_rbhash_cap= capacity, pollfd_rbhash_ref, pollfd_rbhash_i= 0;
      int pollfd_rbhash_cmp;
      node_id= 0;
      if (pollfd_rbhash_cap <= POLLFD_RBHASH_MAX_ELEMENTS_8) {
         const uint8_t *pollfd_rbhash_w= (const uint8_t *) pollfd_rbhash_tbl;
         pollfd_rbhash_ref= POLLFD_RBHASH_TABLE_WORD_OFS(pollfd_rbhash_cap) + (bucket_idx);
         node_id= pollfd_rbhash_w[pollfd_rbhash_ref] >> 1;
         while (node_id) {
            if (!(pollfd_rbhash_cmp= (fd < pollset[node_id-1].fd? -1 : fd > pollset[node_id-1].fd)))
               break;
            pollfd_rbhash_ref= (node_id << 1) | (pollfd_rbhash_cmp > 0);
            ++pollfd_rbhash_i;
            #if !POLLFD_RBHASH_RUN_WITH_SCISSORS
            if (pollfd_rbhash_i >= POLLFD_RBHASH_MAX_TREE_HEIGHT_8 + 1) { /* deeper than any valid tree */
               node_id= 0;
               pollfd_rbhash_i= (size_t) -1;
               break;
            }
            #endif
            node_id= pollfd_rbhash_w[pollfd_rbhash_ref] >> 1;
         }
      }
      else if (pollfd_rbhash_cap <= POLLFD_RBHASH_MAX_ELEMENTS_16) {
         const uint16_t *pollfd_rbhash_w= (const uint16_t *) pollfd_rbhash_tbl;
         pollfd_rbhash_ref= POLLFD_RBHASH_TABLE_WORD_OFS(pollfd_rbhash_cap) + (bucket_idx);
         node_id= pollfd_rbhash_w[pollfd_rbhash_ref] >> 1;
         while (node_id) {
            if (!(pollfd_rbhash_cmp= (fd < pollset[node_id-1].fd? -1 : fd > pollset[node_id-1].fd)))
               break;
            pollfd_rbhash_ref= (node_id << 1) | (pollfd_rbhash_cmp > 0);
            ++pollfd_rbhash_i;
            #if !POLLFD_RBHASH_RUN_WITH_SCISSORS
            if (pollfd_rbhash_i >= POLLFD_RBHASH_MAX_TREE_HEIGHT_16 + 1) { /* deeper than any valid tree */
               node_id= 0;
               pollfd_rbhash_i= (size_t) -1;
               break;
            }
            #endif
            node_id= pollfd_rbhash_w[pollfd_rbhash_ref] >> 1;
         }
      }
   }
   return node_id;
}
