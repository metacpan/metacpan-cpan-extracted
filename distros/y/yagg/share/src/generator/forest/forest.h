#ifndef FOREST_H
#define FOREST_H

#include <string>
#include <vector>
#include <map>
#include <utility>
#include <typeindex>

using namespace std;

// The strings of nonterminals with no actions and no equivalence terminals
// below them, as a lazy shared forest. Each such nonterminal and each
// terminal is described once by a Forest_Symbol: its productions and their
// rules. The only thing computed ahead is whether a symbol has any strings
// at a length, which is kept per symbol and length, and shared by every
// rule that uses it. A string is never stored: it is the choice of a
// production and length allocation at each node of a derivation, which
// Forest_Cursor computes from the grammar as it goes, like a generator in
// Python. These nonterminals use it instead of searching: it gives the same
// strings, in the same order.
//
// It also keeps, per symbol and length, the first derivation (which the
// cursor goes back to every time a rule before it moves on), whether that is
// the only one, and a leaf's tokens. So memory grows with the number of
// symbols and lengths used, not with the number of strings or of
// alternatives, and the first string costs about one derivation's work.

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
  typedef const vector<string>& (*Token_Getter)(const unsigned int in_length);

  struct Production
  {
    // The production applies at in_length == length if exact, or at
    // in_length >= length otherwise
    bool exact;
    unsigned int length;
    vector<const Forest_Symbol*> children;

    // Whether children i and after have strings at a total length r:
    // suffix[i][r], -1 when not yet known
    mutable vector< vector<signed char> > suffix;
    // The largest length that rule i can have when it and the ones after it
    // have r in total: largest[i][r] - 1, 0 when not yet known. Kept only
    // when the grammar has no same-length cycle.
    mutable vector< vector<unsigned int> > largest;

    bool Applies(const unsigned int in_length) const
      { return exact ? in_length == length : in_length >= length; }
  };

  // A nonterminal
  Forest_Symbol(const type_index &in_type);
  // A terminal, whose tokens at a length come from in_tokens
  Forest_Symbol(const type_index &in_type, Token_Getter in_tokens);

  void Add_Production(const bool in_exact, const unsigned int in_length,
    const vector<const Forest_Symbol*> &in_children);

  type_index type;
  bool is_terminal;
  Token_Getter terminal_tokens;
  // For an equivalence terminal, how many values it has, counting no
  // further than the argument: the sampler counts its strings by how many
  // values earlier instances use. NULL for any other symbol.
  typedef unsigned int (*Value_Counter)(const unsigned int in_maximum);
  Value_Counter equivalence_values;
  vector<Production> productions;
  // Whether its productions have been added. A symbol's productions can
  // refer to symbols whose own productions aren't added yet.
  bool filled;

  // Whether it has strings at a length: -1 when not yet known
  mutable vector<signed char> has_strings;
  // Whether, at a length, every production with strings there is one leaf:
  // -1 when not yet known, 2 while being computed
  mutable vector<signed char> leaf;
  // A leaf's tokens at a length, kept in a map so that they stay where they
  // are, and found by length in leaf_tokens_at: NULL when not yet known
  mutable map<unsigned int, vector<string> > leaf_tokens;
  mutable vector<const vector<string>*> leaf_tokens_at;

  // Its first derivation at a length, with depths from 0, when the grammar
  // has no same-length cycle: the cursor goes back to it whenever a rule
  // before it moves on. first_known: -1 when not yet known, 0 when it has
  // none.
  mutable vector<signed char> first_known;
  mutable vector< vector<Forest_Entry> > first_derivation;
  // Whether its first derivation at a length is its only alternative there,
  // when the grammar has no same-length cycle: -1 when not yet known
  mutable vector<signed char> only_first;
};

// ---------------------------------------------------------------------------

class Forest
{
public:
  // Whether the symbol has strings at the length. A nonterminal that needs
  // itself at the same length, directly or not, gets no strings that way, as
  // when the generator searches (see Nonterminal_Rule::Reset_String). An
  // answer that depends on which nonterminals were being computed isn't
  // kept.
  static bool Has_Strings(const Forest_Symbol &in_symbol,
    const unsigned int in_length)
  {
    if (in_length < in_symbol.has_strings.size() &&
        in_symbol.has_strings[in_length] >= 0)
      return in_symbol.has_strings[in_length] != 0;
    return Compute_Has_Strings(in_symbol, in_length);
  }

  // A terminal, or a nonterminal whose productions with strings at the
  // length are each one leaf, such as digit : NUMBER | LETTER, or
  // factor : 'x' | 'y' | '(' expr ')' at length 1. The cursor moves through
  // all of its tokens there as one list.
  static bool Is_Leaf(const Forest_Symbol &in_symbol,
    const unsigned int in_length);
  static const vector<string>& Leaf_Tokens(const Forest_Symbol &in_symbol,
    const unsigned int in_length);

  // The first length allocation of the production at the length whose rules
  // all have strings, in the order Rule_List tries them: all of the length
  // to the first rule, then moved toward the last rule like an odometer (see
  // Rule_List::Increment_Allocation). False if there is none.
  static bool First_Allocation(const Forest_Symbol::Production &in_production,
    const unsigned int in_length, vector<unsigned int> &out_allocation);
  // The next one after io_allocation, in the same order
  static bool Next_Allocation(const Forest_Symbol::Production &in_production,
    const unsigned int in_length, vector<unsigned int> &io_allocation);

  // Whether a nonterminal can derive itself at the same length. Only then
  // does a cursor need to check the nonterminals above the one it expands,
  // and only otherwise can it keep first derivations. Written by yagg in
  // model/utility/grammar_properties.cc.
  static bool Has_Same_Length_Cycle() { return s_same_length_cycle; }

private:
  // The sampler skips the lengths that Suffix_Has_Strings rules out
  template <typename> friend class Sampler_Of;

  struct Frame
  {
    vector< pair<const Forest_Symbol*,unsigned int> >::size_type depth;
    vector< pair<const Forest_Symbol*,unsigned int> >::size_type saved_cut;
  };

  static bool Enter(const Forest_Symbol &in_symbol,
    const unsigned int in_length, Frame &out_frame);
  static bool Leave(const Frame &in_frame);

  // The slow paths of Has_Strings and Suffix_Has_Strings: compute the
  // answer when it isn't memoized yet, and memoize it when it can be kept
  static bool Compute_Has_Strings(const Forest_Symbol &in_symbol,
    const unsigned int in_length);

  static bool Suffix_Has_Strings(const Forest_Symbol::Production &in_production,
    const unsigned int in_index, const unsigned int in_length)
  {
    if (in_index == in_production.children.size())
      return in_length == 0;
    const vector<signed char> &known = in_production.suffix[in_index];
    if (in_length < known.size() && known[in_length] >= 0)
      return known[in_length] != 0;
    return Compute_Suffix_Has_Strings(in_production, in_index, in_length);
  }
  static bool Compute_Suffix_Has_Strings(
    const Forest_Symbol::Production &in_production,
    const unsigned int in_index, const unsigned int in_length);
  // The largest length that rule in_index can have, when it and the ones
  // after it have in_length in total
  static unsigned int Largest_Length(
    const Forest_Symbol::Production &in_production,
    const unsigned int in_index, const unsigned int in_length);
  static void Fill_Allocation(const Forest_Symbol::Production &in_production,
    unsigned int in_index, unsigned int in_length,
    vector<unsigned int> &io_allocation);

  static vector< pair<const Forest_Symbol*,unsigned int> > s_building;
  static vector< pair<const Forest_Symbol*,unsigned int> >::size_type
    s_lowest_cut;
  static const bool s_same_length_cycle;
};

// ---------------------------------------------------------------------------

#include "generator/rule/rule.h"
#include "generator/rule/equivalence_terminal_rule.h"
#include <type_traits>

// The tokens of terminal class T at a length: the strings that an instance
// of it gives there, which don't depend on any other rule's.
template <class T>
const vector<string>& Terminal_Tokens(const unsigned int in_length)
{
  static map<unsigned int, vector<string> > tokens_at;

  map<unsigned int, vector<string> >::iterator found =
    tokens_at.find(in_length);
  if (found != tokens_at.end())
    return found->second;

  vector<string> &tokens = tokens_at[in_length];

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

  return tokens;
}

// How many values equivalence terminal class T has, counting no further than
// in_maximum
template <class T>
unsigned int Equivalence_Values(const unsigned int in_maximum)
{
  static map<unsigned int, unsigned int> known;

  map<unsigned int, unsigned int>::iterator found = known.find(in_maximum);
  if (found != known.end())
    return found->second;

  T terminal;
  const unsigned int values = terminal.Values_Up_To(in_maximum);
  known[in_maximum] = values;

  return values;
}

// The equivalence terminals get Equivalence_Values, the others nothing
template <class T, bool is_equivalence>
struct Equivalence_Counter
{
  static Forest_Symbol::Value_Counter Get() { return NULL; }
};

template <class T>
struct Equivalence_Counter<T, true>
{
  static Forest_Symbol::Value_Counter Get() { return &Equivalence_Values<T>; }
};

template <class T>
Forest_Symbol Make_Terminal_Symbol()
{
  Forest_Symbol symbol(type_index(typeid(T)), &Terminal_Tokens<T>);
  symbol.equivalence_values = Equivalence_Counter<T,
    is_base_of<Equivalence_Terminal_Rule, T>::value>::Get();

  return symbol;
}

template <class T>
const Forest_Symbol& Terminal_Symbol()
{
  static Forest_Symbol symbol(Make_Terminal_Symbol<T>());

  return symbol;
}

// ---------------------------------------------------------------------------

// A string of a forest: the production chosen at each node of its
// derivation, with its rules' lengths, and the token chosen at each leaf.
// The derivation is kept in preorder, so writing the string out is one pass
// over it.
class Forest_Cursor
{
public:
  Forest_Cursor() : m_first_changed(0), m_total_bytes(0) {}

  // Start at the first string of the symbol at the length. False if it has
  // none.
  bool Reset(const Forest_Symbol *in_symbol, const unsigned int in_length);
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
  typedef Forest_Entry Entry;

  vector<Entry> m_entries;
  // The first entry that the last Next() changed
  unsigned int m_first_changed;
  string::size_type m_total_bytes;

  // The nonterminals above the one being expanded, with their lengths.
  // One can't be used again below itself at the same length.
  vector< pair<const Forest_Symbol*,unsigned int> > m_path;

  // Scratch space for Next_Alternative, kept to avoid allocating: the
  // derivation that replaces one, and the allocation
  vector<Entry> m_rebuilt;
  vector<unsigned int> m_allocation;

  void Update_Offsets();
  void Replace(const vector<Entry>::size_type in_start,
    const vector<Entry>::size_type in_end);

  bool On_Path(const Forest_Symbol *in_symbol,
    const unsigned int in_length) const;
  void Set_Path(const vector<Entry>::size_type in_position);

  // Append the first derivation of the symbol at the length. False, with
  // nothing appended, if it has none here.
  bool Append_First(const Forest_Symbol *in_symbol,
    const unsigned int in_length, const unsigned int in_depth,
    vector<Entry> &out);
  // Append the derivations of the production's rules at their allocated
  // lengths. False, with nothing appended, if one has none here.
  bool Append_Children(const Forest_Symbol::Production &in_production,
    const vector<unsigned int> &in_allocation, const unsigned int in_depth,
    vector<Entry> &out);
  // Move the nonterminal at in_position on to its next production or
  // allocation. False if it has no more: then it is back at its first.
  bool Next_Alternative(const vector<Entry>::size_type in_position);
};

#endif // FOREST_H
