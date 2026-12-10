#ifndef FOREST_H
#define FOREST_H

#include <string>
#include <vector>
#include <map>
#include <utility>
#include <typeindex>
#include <cstdint>

using namespace std;

// The strings of a nonterminal at one length, as a shared forest: which of
// its productions and length allocations give strings, and for each one the
// forest of each of its rules at its allocated length. A string is never
// stored whole: it is the choice of an alternative at each node down to the
// terminals. Nonterminals with no actions and no equivalence terminals
// below them use these instead of searching: they only ever give the same
// strings, in the same order.
//
// The forest for a nonterminal at a length is built once and shared by every
// rule that uses it, so it grows with the number of rules, lengths and
// allocations, not with the number of strings. Each node also counts its
// strings.

struct Forest_Node
{
  struct Alternative
  {
    // The forests of the production's rules, at their allocated lengths
    vector<const Forest_Node*> children;
    uint64_t count;
  };

  // A terminal's node holds its tokens. A nonterminal's node holds its
  // alternatives.
  bool is_terminal;
  // Each one as Rule::Append_Token writes it, but without the final NUL
  vector<string> tokens;
  vector<Alternative> alternatives;

  // How many strings, or UINT64_MAX if there are more
  uint64_t count;

  Forest_Node() : is_terminal(false), count(0) {}
};

// ---------------------------------------------------------------------------

class Forest
{
public:
  typedef const Forest_Node* (*Child_Getter)(const unsigned int in_length);

  // A nonterminal that needs itself at the same length, directly or not, gets
  // no strings that way, as when the generator searches (see
  // Nonterminal_Rule::Reset_String). A node built below such a cut depends on
  // which nonterminals were being built, so it isn't kept for later.
  struct Frame
  {
    vector< pair<type_index,unsigned int> >::size_type depth;
    vector< pair<type_index,unsigned int> >::size_type saved_cut;
  };

  // False if the nonterminal is already being built at this length: then its
  // forest is Empty() here, and Leave mustn't be called.
  static bool Enter(const type_index &in_type, const unsigned int in_length,
    Frame &out_frame);
  // Finish a nonterminal's node. One whose alternatives are each a single
  // terminal, such as digit : NUMBER | LETTER, becomes one terminal node
  // with all their tokens, which the cursor moves through in one step.
  static void Finish(Forest_Node &io_node);

  // Whether the node just built can be kept and reused
  static bool Leave(const Frame &in_frame);

  static const Forest_Node* Empty();
  // A node that lives as long as the program
  static Forest_Node* New_Node();

  // Add the alternatives of a production of the given rules, in the order in
  // which the generator tries their length allocations.
  static void Add_Production(Forest_Node &io_node,
    const unsigned int in_length, const Child_Getter *in_children,
    const unsigned int in_child_count);

  // The node of a terminal at a length, from the strings an instance of it
  // gives
  static const Forest_Node* Terminal_Node(const vector<string> &in_tokens);

  // Statistics, for YAGG_FOREST_STATS
  static unsigned long Node_Count();
  static unsigned long Alternative_Count();

private:
  static vector< pair<type_index,unsigned int> > s_building;
  static vector< pair<type_index,unsigned int> >::size_type s_lowest_cut;
};

// ---------------------------------------------------------------------------

#include "generator/rule/rule.h"

// The forest of terminal class T at a length: the strings that an instance
// of it gives there, which don't depend on any other rule's.
template <class T>
const Forest_Node* Terminal_Forest(const unsigned int in_length)
{
  static map<unsigned int, const Forest_Node*> nodes;

  map<unsigned int, const Forest_Node*>::const_iterator found =
    nodes.find(in_length);
  if (found != nodes.end())
    return found->second;

  vector<string> tokens;

  T terminal;
  terminal.Initialize(in_length, NULL);
  // Reset it first, as Rule_List does: a terminal's Check_For_String may
  // count its string before Is_Valid resets it
  terminal.Reset_String();
  while (terminal.Check_For_String())
  {
    string token;
    terminal.Append_Tokens(token);
    // Keep it as Rule::Append_Token gets it
    if (!token.empty())
      token.resize(token.size() - 1);
    tokens.push_back(token);
  }

  const Forest_Node *node = Forest::Terminal_Node(tokens);
  nodes[in_length] = node;

  return node;
}

// ---------------------------------------------------------------------------

// A string of a forest: the alternative chosen at each node of its
// derivation, and the token chosen at each terminal. The derivation is kept
// in preorder, so writing the string out is one pass over it.
class Forest_Cursor
{
public:
  Forest_Cursor() : m_first_changed(0), m_total_bytes(0) {}

  // Start at the first string of the node, which must have some
  void Reset(const Forest_Node *in_node);
  // Go on to the next string, in the order the generator would search for
  // them. False when there are no more, and the cursor is back at the first.
  bool Next();

  void Append_Tokens(string &out_string) const;
  // Append only the tokens that the last Next() changed, and those after
  // them: the ones before them take Unchanged_Bytes()
  void Append_Changed_Tokens(string &out_string) const;

  // How many bytes of tokens, as Append_Tokens writes them, are the same
  // as before the last Next()
  string::size_type Unchanged_Bytes() const
  {
    return m_first_changed < m_entries.size() ?
      m_entries[m_first_changed].offset : m_total_bytes;
  }

private:
  struct Entry
  {
    const Forest_Node *node;
    // The alternative, or the token of a terminal
    unsigned int choice;
    // How far below the cursor's node it is
    unsigned int depth;
    // Where its tokens start in what Append_Tokens writes
    string::size_type offset;
  };

  vector<Entry> m_entries;
  // The first entry that the last Next() changed
  unsigned int m_first_changed;
  string::size_type m_total_bytes;

  // Recompute the offsets from the first changed entry on
  void Update_Offsets();
  // Scratch space, kept to avoid allocating
  vector<Entry> m_rebuilt;

  vector<Entry>::size_type Derivation_End(
    const vector<Entry>::size_type in_position) const;
  void Choose(const vector<Entry>::size_type in_position,
    const unsigned int in_choice);
  static void Append_First(const Forest_Node *in_node,
    const unsigned int in_depth, vector<Entry> &out);
};

#endif // FOREST_H
