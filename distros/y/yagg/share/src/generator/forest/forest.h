#ifndef FOREST_H
#define FOREST_H

#include <string>
#include <vector>
#include <map>
#include <utility>
#include <typeindex>

#include "generator/rule/rule_type.h"

using namespace std;

// The strings of nonterminals with no actions and no equivalence terminals below them, as a lazy shared forest. Each
// such nonterminal and each terminal is described once by a Forest_Symbol: its productions and their rules. The only
// thing computed ahead is whether a symbol has any strings at a length, which is kept per symbol and length, and shared
// by every rule that uses it. A string is never stored: it is the choice of a production and length allocation at each
// node of a derivation, which Forest_Cursor computes from the grammar as it goes, like a generator in Python. These
// nonterminals use it instead of searching: it gives the same strings, in the same order.
//
// It also keeps, per symbol and length, the first derivation (which the cursor goes back to every time a rule before it
// moves on), whether that is the only one, and a leaf's tokens. So memory grows with the number of symbols and lengths
// used, not with the number of strings or of alternatives, and the first string costs about one derivation's work.

struct Forest_Symbol;

// A node of a derivation, kept by Forest_Cursor in preorder
struct Forest_Entry
{
  const Forest_Symbol *symbol;
  unsigned int length;
  // The production, or the token of a leaf
  unsigned int choice;
  // How far below the cursor's symbol it is
  unsigned int depth;
  // Whether it is at its first production and allocation
  bool first;
  // A leaf's tokens
  const vector<string> *tokens;
  // Where its tokens start in what Forest_Cursor::Append_Tokens writes
  string::size_type offset;
};

struct Forest_Symbol
{
  // Makes an instance of a terminal's class
  typedef Rule *(*Terminal_Maker)();

  struct Production
  {
    // The production applies at in_length == length if exact, or at in_length >= length otherwise
    bool exact;
    unsigned int length;
    vector<const Forest_Symbol *> children;

    // Whether children i and after have strings at a total length r: suffix[i][r], -1 when not yet known
    mutable vector<vector<signed char>> suffix;
    // The largest length that rule i can have when it and the ones after it have r in total: largest[i][r] - 1, 0 when
    // not yet known. Kept only when the grammar has no same-length cycle.
    mutable vector<vector<unsigned int>> largest;

    bool Applies(const unsigned int in_length) const { return exact ? in_length == length : in_length >= length; }
  };

  // A nonterminal
  Forest_Symbol(const type_index &in_type);
  // A terminal, whose tokens at a length come from instances that in_make_terminal makes
  Forest_Symbol(const type_index &in_type, Terminal_Maker in_make_terminal, const bool in_is_equivalence);

  void Add_Production(const bool in_exact, const unsigned int in_length,
                      const vector<const Forest_Symbol *> &in_children);

  // A terminal's tokens at a length: the strings that an instance of it gives there, which don't depend on any other
  // rule's
  const vector<string> &Terminal_Tokens(const unsigned int in_length) const;
  // For an equivalence terminal, how many values it has, counting no further than in_maximum: the sampler counts its
  // strings by how many values earlier instances use
  unsigned int Equivalence_Values(const unsigned int in_maximum) const;

  type_index type;
  bool is_terminal;
  bool is_equivalence;
  Terminal_Maker make_terminal;
  vector<Production> productions;
  // Whether its productions have been added. A symbol's productions can refer to symbols whose own productions aren't
  // added yet.
  bool filled;

  // Whether it has strings at a length: -1 when not yet known
  mutable vector<signed char> has_strings;
  // Whether, at a length, every production with strings there is one leaf: -1 when not yet known, 2 while being
  // computed
  mutable vector<signed char> leaf;
  // A leaf's tokens at a length, kept in a map so that they stay where they are, and found by length in leaf_tokens_at:
  // nullptr when not yet known
  mutable map<unsigned int, vector<string>> leaf_tokens;
  mutable vector<const vector<string> *> leaf_tokens_at;

  // Its first derivation at a length, with depths from 0, when the grammar has no same-length cycle: the cursor goes
  // back to it whenever a rule before it moves on. first_known: -1 when not yet known, 0 when it has none.
  mutable vector<signed char> first_known;
  mutable vector<vector<Forest_Entry>> first_derivation;
  // Whether its first derivation at a length is its only alternative there, when the grammar has no same-length cycle:
  // -1 when not yet known
  mutable vector<signed char> only_first;

private:
  // What Terminal_Tokens and Equivalence_Values found so far, by length and by maximum
  mutable map<unsigned int, vector<string>> m_terminal_tokens;
  mutable map<unsigned int, unsigned int> m_equivalence_values;
};

//----------------------------------------------------------------------------------------------------------------------

class Forest
{
public:
  // Whether the symbol has strings at the length. A nonterminal that needs itself at the same length, directly or not,
  // gets no strings that way, as when the generator searches (see Nonterminal_Rule::Reset_String). An answer that
  // depends on which nonterminals were being computed isn't kept.
  static bool Has_Strings(const Forest_Symbol &in_symbol, const unsigned int in_length)
  {
    if (in_length < in_symbol.has_strings.size() && in_symbol.has_strings[in_length] >= 0)
      return in_symbol.has_strings[in_length] != 0;
    return Compute_Has_Strings(in_symbol, in_length);
  }

  // A terminal, or a nonterminal whose productions with strings at the length are each one leaf, such as digit : NUMBER
  // | LETTER, or factor : 'x' | 'y' | '(' expr ')' at length 1. The cursor moves through all of its tokens there as one
  // list.
  static bool Is_Leaf(const Forest_Symbol &in_symbol, const unsigned int in_length);
  static const vector<string> &Leaf_Tokens(const Forest_Symbol &in_symbol, const unsigned int in_length);

  // The first length allocation of the production at the length whose rules all have strings, in the order Rule_List
  // tries them: all of the length to the first rule, then moved toward the last rule like an odometer (see
  // Rule_List::Increment_Allocation). False if there is none.
  static bool First_Allocation(const Forest_Symbol::Production &in_production, const unsigned int in_length,
                               vector<unsigned int> &out_allocation);
  // The next one after io_allocation, in the same order
  static bool Next_Allocation(const Forest_Symbol::Production &in_production, const unsigned int in_length,
                              vector<unsigned int> &io_allocation);

  // Whether a nonterminal can derive itself at the same length. Only then does a cursor need to check the nonterminals
  // above the one it expands, and only otherwise can it keep first derivations. Written by yagg in
  // model/utility/grammar_properties.cc.
  static bool Has_Same_Length_Cycle() { return s_same_length_cycle; }

  // The most times that the terminal can appear in a string of any of the roots at the length: 0 if they have no
  // strings there. Actions aren't run, so a string that one would reject still counts, and a derivation that the
  // generator cuts because a nonterminal needs itself at the same length counts too, so it may be more than the
  // generator finds, never less. Alternation generators have this many values (see Alternation_Terminal_Rule).
  static unsigned int Most_Occurrences(const vector<const Forest_Symbol *> &in_roots, const unsigned int in_length,
                                       const Forest_Symbol &in_terminal);

private:
  // The sampler skips the lengths that Suffix_Has_Strings rules out
  template <typename> friend class Sampler_Of;

  struct Frame
  {
    vector<pair<const Forest_Symbol *, unsigned int>>::size_type depth;
    vector<pair<const Forest_Symbol *, unsigned int>>::size_type saved_cut;
  };

  static bool Enter(const Forest_Symbol &in_symbol, const unsigned int in_length, Frame &out_frame);
  static bool Leave(const Frame &in_frame);

  // The slow paths of Has_Strings and Suffix_Has_Strings: compute the answer when it isn't memoized yet, and memoize it
  // when it can be kept
  static bool Compute_Has_Strings(const Forest_Symbol &in_symbol, const unsigned int in_length);

  static bool Suffix_Has_Strings(const Forest_Symbol::Production &in_production, const unsigned int in_index,
                                 const unsigned int in_length)
  {
    if (in_index == in_production.children.size())
      return in_length == 0;
    const vector<signed char> &known = in_production.suffix[in_index];
    if (in_length < known.size() && known[in_length] >= 0)
      return known[in_length] != 0;
    return Compute_Suffix_Has_Strings(in_production, in_index, in_length);
  }

  static bool Compute_Suffix_Has_Strings(const Forest_Symbol::Production &in_production, const unsigned int in_index,
                                         const unsigned int in_length);
  // The largest length that rule in_index can have, when it and the ones after it have in_length in total
  static unsigned int Largest_Length(const Forest_Symbol::Production &in_production, const unsigned int in_index,
                                     const unsigned int in_length);
  static void Fill_Allocation(const Forest_Symbol::Production &in_production, unsigned int in_index,
                              unsigned int in_length, vector<unsigned int> &io_allocation);

  static vector<pair<const Forest_Symbol *, unsigned int>> s_building;
  static vector<pair<const Forest_Symbol *, unsigned int>>::size_type s_lowest_cut;
  static const bool s_same_length_cycle;
};

//----------------------------------------------------------------------------------------------------------------------

//----------------------------------------------------------------------------------------------------------------------

// A string of a forest: the production chosen at each node of its derivation, with its rules' lengths, and the token
// chosen at each leaf. The derivation is kept in preorder, so writing the string out is one pass over it.
class Forest_Cursor
{
public:
  Forest_Cursor() : m_first_changed(0), m_total_bytes(0) {}

  // Start at the first string of the symbol at the length. False if it has none.
  bool Reset(const Forest_Symbol *in_symbol, const unsigned int in_length);
  // Go on to the next string, in the order the generator would search for them. False when there are no more, and the
  // cursor is back at the first.
  bool Next();

  void Append_Tokens(string &out_string) const;
  // Append only the tokens that the last Next() changed, and those after them: the ones before them take
  // Unchanged_Bytes()
  void Append_Changed_Tokens(string &out_string) const;

  // How many bytes of tokens, as Append_Tokens writes them, are the same as before the last Next()
  string::size_type Unchanged_Bytes() const
  {
    return m_first_changed < m_entries.size() ? m_entries[m_first_changed].offset : m_total_bytes;
  }

private:
  typedef Forest_Entry Entry;

  vector<Entry> m_entries;
  // The first entry that the last Next() changed
  unsigned int m_first_changed;
  string::size_type m_total_bytes;

  // The nonterminals above the one being expanded, with their lengths. One can't be used again below itself at the same
  // length.
  vector<pair<const Forest_Symbol *, unsigned int>> m_path;

  // Scratch space for Next_Alternative, kept to avoid allocating: the derivation that replaces one, and the allocation
  vector<Entry> m_rebuilt;
  vector<unsigned int> m_allocation;

  void Update_Offsets();
  void Replace(const vector<Entry>::size_type in_start, const vector<Entry>::size_type in_end);

  bool On_Path(const Forest_Symbol *in_symbol, const unsigned int in_length) const;
  void Set_Path(const vector<Entry>::size_type in_position);

  // Append the first derivation of the symbol at the length. False, with nothing appended, if it has none here.
  bool Append_First(const Forest_Symbol *in_symbol, const unsigned int in_length, const unsigned int in_depth,
                    vector<Entry> &out);
  // Append the derivations of the production's rules at their allocated lengths. False, with nothing appended, if one
  // has none here.
  bool Append_Children(const Forest_Symbol::Production &in_production, const vector<unsigned int> &in_allocation,
                       const unsigned int in_depth, vector<Entry> &out);
  // Move the nonterminal at in_position on to its next production or allocation. False if it has no more: then it is
  // back at its first.
  bool Next_Alternative(const vector<Entry>::size_type in_position);
};

#endif // FOREST_H
