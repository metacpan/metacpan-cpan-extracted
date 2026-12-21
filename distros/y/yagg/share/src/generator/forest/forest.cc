#include "generator/forest/forest.h"
#include "generator/rule/rule.h"
#include "generator/rule/equivalence_terminal_rule.h"
#include <cassert>
#include <algorithm>
#include <tuple>

using namespace std;

typedef vector<pair<const Forest_Symbol *, unsigned int>> Symbol_Stack;

Symbol_Stack Forest::s_building;
Symbol_Stack::size_type Forest::s_lowest_cut = (Symbol_Stack::size_type)-1;

static const Symbol_Stack::size_type NO_CUT = (Symbol_Stack::size_type)-1;

//----------------------------------------------------------------------------------------------------------------------

Forest_Symbol::Forest_Symbol(const type_index &in_type)
    : type(in_type), is_terminal(false), is_equivalence(false), make_terminal(nullptr), filled(false)
{
}

//----------------------------------------------------------------------------------------------------------------------

Forest_Symbol::Forest_Symbol(const type_index &in_type, Terminal_Maker in_make_terminal, const bool in_is_equivalence)
    : type(in_type), is_terminal(true), is_equivalence(in_is_equivalence), make_terminal(in_make_terminal), filled(true)
{
}

//----------------------------------------------------------------------------------------------------------------------

const Forest_Symbol &Find_Terminal_Symbol(const type_info &in_type, Rule *(*in_make_terminal)(),
                                          const bool in_is_equivalence)
{
  // Kept until the program ends, as the generated nonterminals' symbols are
  static map<type_index, Forest_Symbol *> symbols;

  Forest_Symbol *&symbol = symbols[type_index(in_type)];

  if (symbol == nullptr)
    symbol = new Forest_Symbol(type_index(in_type), in_make_terminal, in_is_equivalence);

  return *symbol;
}

//----------------------------------------------------------------------------------------------------------------------

const vector<string> &Forest_Symbol::Terminal_Tokens(const unsigned int in_length) const
{
  map<unsigned int, vector<string>>::iterator found = m_terminal_tokens.find(in_length);
  if (found != m_terminal_tokens.end())
    return found->second;

  vector<string> &tokens = m_terminal_tokens[in_length];

  Rule *terminal = make_terminal();
  terminal->Initialize(in_length, nullptr);
  // Reset it first, as Rule_List does: a terminal's Check_For_String may count its string before Is_Valid resets it
  terminal->Reset_String();

  while (terminal->Check_For_String())
  {
    string token;
    terminal->Append_Tokens(token);
    // Keep it as Rule::Append_Token gets it
    if (!token.empty())
      token.resize(token.size() - 1);
    tokens.push_back(token);
  }

  delete terminal;

  return tokens;
}

//----------------------------------------------------------------------------------------------------------------------

unsigned int Forest_Symbol::Equivalence_Values(const unsigned int in_maximum) const
{
  map<unsigned int, unsigned int>::iterator found = m_equivalence_values.find(in_maximum);
  if (found != m_equivalence_values.end())
    return found->second;

  Rule *terminal = make_terminal();
  const unsigned int values = dynamic_cast<Equivalence_Terminal_Rule *>(terminal)->Values_Up_To(in_maximum);
  delete terminal;

  m_equivalence_values[in_maximum] = values;

  return values;
}

//----------------------------------------------------------------------------------------------------------------------

void Forest_Symbol::Add_Production(const bool in_exact, const unsigned int in_length,
                                   const vector<const Forest_Symbol *> &in_children)
{
  Production production;
  production.exact = in_exact;
  production.length = in_length;
  production.children = in_children;
  production.suffix.resize(in_children.size());

  productions.push_back(production);
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest::Enter(const Forest_Symbol &in_symbol, const unsigned int in_length, Frame &out_frame)
{
  for (Symbol_Stack::size_type i = 0; i < s_building.size(); i++)
  {
    if (s_building[i].first == &in_symbol && s_building[i].second == in_length)
    {
      if (i < s_lowest_cut)
        s_lowest_cut = i;

      return false;
    }
  }

  out_frame.depth = s_building.size();
  out_frame.saved_cut = s_lowest_cut;

  s_lowest_cut = NO_CUT;
  s_building.push_back(make_pair(&in_symbol, in_length));

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest::Leave(const Frame &in_frame)
{
  s_building.pop_back();

  // Cut at a nonterminal being computed outside this one: the answer depends on that, and the cut carries on outward
  const bool keep = s_lowest_cut >= in_frame.depth;

  if (keep)
    s_lowest_cut = in_frame.saved_cut;
  else if (in_frame.saved_cut < s_lowest_cut)
    s_lowest_cut = in_frame.saved_cut;

  return keep;
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest::Compute_Has_Strings(const Forest_Symbol &in_symbol, const unsigned int in_length)
{
  if (in_symbol.is_terminal)
  {
    if (in_symbol.has_strings.size() <= in_length)
      in_symbol.has_strings.resize(in_length + 1, -1);
    in_symbol.has_strings[in_length] = in_symbol.Terminal_Tokens(in_length).empty() ? 0 : 1;
    return in_symbol.has_strings[in_length] != 0;
  }

  Frame frame;

  if (!Enter(in_symbol, in_length, frame))
    return false;

  bool result = false;

  for (vector<Forest_Symbol::Production>::const_iterator a_production = in_symbol.productions.begin();
       a_production != in_symbol.productions.end(); a_production++)
  {
    if (a_production->Applies(in_length) && Suffix_Has_Strings(*a_production, 0, in_length))
    {
      result = true;
      break;
    }
  }

  if (Leave(frame))
  {
    if (in_symbol.has_strings.size() <= in_length)
      in_symbol.has_strings.resize(in_length + 1, -1);
    in_symbol.has_strings[in_length] = result ? 1 : 0;
  }

  return result;
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest::Compute_Suffix_Has_Strings(const Forest_Symbol::Production &in_production, const unsigned int in_index,
                                        const unsigned int in_length)
{
  const unsigned int child_count = in_production.children.size();

  vector<signed char> &known = in_production.suffix[in_index];

  // An answer that met a nonterminal being computed depends on it
  const Symbol_Stack::size_type saved_cut = s_lowest_cut;
  s_lowest_cut = NO_CUT;

  bool result = false;
  const Forest_Symbol &child = *in_production.children[in_index];

  if (in_index + 1 == child_count)
    result = Has_Strings(child, in_length);
  else
  {
    for (unsigned int length = in_length + 1; length > 0; length--)
    {
      if (Has_Strings(child, length - 1) && Suffix_Has_Strings(in_production, in_index + 1, in_length - (length - 1)))
      {
        result = true;
        break;
      }
    }
  }

  const bool dependent = s_lowest_cut != NO_CUT;

  if (saved_cut < s_lowest_cut)
    s_lowest_cut = saved_cut;

  if (!dependent)
  {
    if (known.size() <= in_length)
      known.resize(in_length + 1, -1);
    known[in_length] = result ? 1 : 0;
  }

  return result;
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest::Is_Leaf(const Forest_Symbol &in_symbol, const unsigned int in_length)
{
  if (in_symbol.is_terminal)
    return true;

  if (in_length < in_symbol.leaf.size())
  {
    const signed char known = in_symbol.leaf[in_length];
    if (known == 0 || known == 1)
      return known == 1;

    // Needs itself at the same length: not a leaf
    if (known == 2)
      return false;
  }
  else
    in_symbol.leaf.resize(in_length + 1, -1);

  in_symbol.leaf[in_length] = 2;

  bool leaf = false;

  for (vector<Forest_Symbol::Production>::const_iterator a_production = in_symbol.productions.begin();
       a_production != in_symbol.productions.end(); a_production++)
  {
    if (!a_production->Applies(in_length) || !Suffix_Has_Strings(*a_production, 0, in_length))
      continue;

    leaf = a_production->children.size() == 1 && Is_Leaf(*a_production->children[0], in_length);

    if (!leaf)
      break;
  }

  in_symbol.leaf[in_length] = leaf ? 1 : 0;

  return leaf;
}

//----------------------------------------------------------------------------------------------------------------------

const vector<string> &Forest::Leaf_Tokens(const Forest_Symbol &in_symbol, const unsigned int in_length)
{
  if (in_length < in_symbol.leaf_tokens_at.size() && in_symbol.leaf_tokens_at[in_length] != nullptr)
    return *in_symbol.leaf_tokens_at[in_length];

  if (in_symbol.leaf_tokens_at.size() <= in_length)
    in_symbol.leaf_tokens_at.resize(in_length + 1, nullptr);

  if (in_symbol.is_terminal)
  {
    in_symbol.leaf_tokens_at[in_length] = &in_symbol.Terminal_Tokens(in_length);
    return *in_symbol.leaf_tokens_at[in_length];
  }

  vector<string> tokens;

  for (vector<Forest_Symbol::Production>::const_iterator a_production = in_symbol.productions.begin();
       a_production != in_symbol.productions.end(); a_production++)
  {
    if (!a_production->Applies(in_length) || !Suffix_Has_Strings(*a_production, 0, in_length))
      continue;

    const vector<string> &child_tokens = Leaf_Tokens(*a_production->children[0], in_length);
    tokens.insert(tokens.end(), child_tokens.begin(), child_tokens.end());
  }

  vector<string> &kept = in_symbol.leaf_tokens[in_length];
  kept.swap(tokens);
  in_symbol.leaf_tokens_at[in_length] = &kept;

  return kept;
}

//----------------------------------------------------------------------------------------------------------------------

// Give rules in_index and after the largest lengths first, in order, so that they all have strings. Rules in_index and
// after must have strings at in_length in total.

void Forest::Fill_Allocation(const Forest_Symbol::Production &in_production, unsigned int in_index,
                             unsigned int in_length, vector<unsigned int> &io_allocation)
{
  const unsigned int child_count = in_production.children.size();

  for (; in_index + 1 < child_count; in_index++)
  {
    const unsigned int length = Largest_Length(in_production, in_index, in_length);

    io_allocation[in_index] = length;
    in_length -= length;
  }

  if (child_count > 0)
    io_allocation[child_count - 1] = in_length;
}

//----------------------------------------------------------------------------------------------------------------------

unsigned int Forest::Largest_Length(const Forest_Symbol::Production &in_production, const unsigned int in_index,
                                    const unsigned int in_length)
{
  const bool keep = !s_same_length_cycle;

  if (keep)
  {
    if (in_production.largest.empty())
      in_production.largest.resize(in_production.children.size());

    const vector<unsigned int> &known = in_production.largest[in_index];
    if (in_length < known.size() && known[in_length] > 0)
      return known[in_length] - 1;
  }

  const Forest_Symbol &child = *in_production.children[in_index];

  unsigned int length = in_length + 1;
  while (length > 0)
  {
    length--;

    if (Has_Strings(child, length) && Suffix_Has_Strings(in_production, in_index + 1, in_length - length))
      break;
  }

  if (keep)
  {
    vector<unsigned int> &known = in_production.largest[in_index];
    if (known.size() <= in_length)
      known.resize(in_length + 1, 0);
    known[in_length] = length + 1;
  }

  return length;
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest::First_Allocation(const Forest_Symbol::Production &in_production, const unsigned int in_length,
                              vector<unsigned int> &out_allocation)
{
  out_allocation.assign(in_production.children.size(), 0);

  if (!in_production.Applies(in_length) || !Suffix_Has_Strings(in_production, 0, in_length))
    return false;

  Fill_Allocation(in_production, 0, in_length, out_allocation);

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

// The odometer order is reverse lexicographic order of the allocations. So the next one lowers the last rule it can,
// short of the last rule, and gives the ones after it the largest lengths that work.

bool Forest::Next_Allocation(const Forest_Symbol::Production &in_production, const unsigned int in_length,
                             vector<unsigned int> &io_allocation)
{
  const unsigned int child_count = in_production.children.size();

  if (child_count < 2)
    return false;

  unsigned int before = 0;

  for (unsigned int i = 0; i + 2 < child_count; i++)
    before += io_allocation[i];

  for (unsigned int i = child_count - 1; i > 0; i--)
  {
    const unsigned int index = i - 1;
    const unsigned int remaining = in_length - before;
    const Forest_Symbol &child = *in_production.children[index];

    for (unsigned int length = io_allocation[index]; length > 0; length--)
    {
      if (Has_Strings(child, length - 1) && Suffix_Has_Strings(in_production, index + 1, remaining - (length - 1)))
      {
        io_allocation[index] = length - 1;
        Fill_Allocation(in_production, index + 1, remaining - (length - 1), io_allocation);
        return true;
      }
    }

    if (index > 0)
      before -= io_allocation[index - 1];
  }

  return false;
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest_Cursor::On_Path(const Forest_Symbol *in_symbol, const unsigned int in_length) const
{
  // Lengths only go down along a path, so the ones at this length are last
  for (Symbol_Stack::size_type i = m_path.size(); i > 0; i--)
  {
    if (m_path[i - 1].second != in_length)
      return false;

    if (m_path[i - 1].first == in_symbol)
      return true;
  }

  return false;
}

//----------------------------------------------------------------------------------------------------------------------

// The path down to the nonterminal at in_position, itself included. Only the ones at its length matter, and only for a
// grammar with a cycle at the same length through more than one nonterminal.

void Forest_Cursor::Set_Path(const vector<Entry>::size_type in_position)
{
  m_path.clear();

  // Without a same-length cycle no nonterminal can be on its own path
  if (!Forest::Has_Same_Length_Cycle())
    return;

  const Entry &entry = m_entries[in_position];

  {
    unsigned int depth = entry.depth;
    vector<Entry>::size_type position = in_position;

    while (depth > 0)
    {
      do
        position--;
      while (m_entries[position].depth != depth - 1);

      if (m_entries[position].length != entry.length)
        break;

      m_path.push_back(make_pair(m_entries[position].symbol, m_entries[position].length));
      depth--;
    }

    reverse(m_path.begin(), m_path.end());
  }

  m_path.push_back(make_pair(entry.symbol, entry.length));
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest_Cursor::Append_Children(const Forest_Symbol::Production &in_production,
                                    const vector<unsigned int> &in_allocation, const unsigned int in_depth,
                                    vector<Entry> &out)
{
  const vector<Entry>::size_type start = out.size();

  for (unsigned int i = 0; i < in_production.children.size(); i++)
  {
    if (!Append_First(in_production.children[i], in_allocation[i], in_depth, out))
    {
      out.resize(start);
      return false;
    }
  }

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest_Cursor::Append_First(const Forest_Symbol *in_symbol, const unsigned int in_length,
                                 const unsigned int in_depth, vector<Entry> &out)
{
  Entry entry;
  entry.symbol = in_symbol;
  entry.length = in_length;
  entry.choice = 0;
  entry.depth = in_depth;
  entry.first = true;
  entry.tokens = nullptr;
  entry.offset = 0;

  if (Forest::Is_Leaf(*in_symbol, in_length))
  {
    entry.tokens = &Forest::Leaf_Tokens(*in_symbol, in_length);

    if (entry.tokens->empty())
      return false;

    out.push_back(entry);
    return true;
  }

  // Without a same-length cycle the first derivation doesn't depend on the nonterminals above, so it is computed once
  const bool keep = !Forest::Has_Same_Length_Cycle();

  if (keep && in_length < in_symbol->first_known.size() && in_symbol->first_known[in_length] >= 0)
  {
    if (in_symbol->first_known[in_length] == 0)
      return false;

    const vector<Entry> &kept = in_symbol->first_derivation[in_length];
    const vector<Entry>::size_type start = out.size();
    out.insert(out.end(), kept.begin(), kept.end());

    for (vector<Entry>::size_type i = start; i < out.size(); i++)
      out[i].depth += in_depth;

    return true;
  }

  bool found = false;
  const vector<Entry>::size_type position = out.size();

  if ((keep || !On_Path(in_symbol, in_length)) && Forest::Has_Strings(*in_symbol, in_length))
  {
    if (!keep)
      m_path.push_back(make_pair(in_symbol, in_length));

    out.push_back(entry);

    vector<unsigned int> allocation;

    for (unsigned int p = 0; !found && p < in_symbol->productions.size(); p++)
    {
      const Forest_Symbol::Production &production = in_symbol->productions[p];

      if (!Forest::First_Allocation(production, in_length, allocation))
        continue;

      do
      {
        if (Append_Children(production, allocation, in_depth + 1, out))
        {
          out[position].choice = p;
          found = true;
          break;
        }
      } while (Forest::Next_Allocation(production, in_length, allocation));
    }

    if (!keep)
      m_path.pop_back();

    // Only when every way to its strings is through a nonterminal above it
    if (!found)
      out.resize(position);
  }

  if (keep)
  {
    if (in_symbol->first_known.size() <= in_length)
    {
      in_symbol->first_known.resize(in_length + 1, -1);
      in_symbol->first_derivation.resize(in_length + 1);
    }

    in_symbol->first_known[in_length] = found ? 1 : 0;

    if (found)
    {
      vector<Entry> &kept = in_symbol->first_derivation[in_length];
      kept.assign(out.begin() + position, out.end());

      for (vector<Entry>::size_type i = 0; i < kept.size(); i++)
        kept[i].depth -= in_depth;
    }
  }

  return found;
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest_Cursor::Next_Alternative(const vector<Entry>::size_type in_position)
{
  const Entry entry = m_entries[in_position];
  const Forest_Symbol *symbol = entry.symbol;
  const bool keep = !Forest::Has_Same_Length_Cycle();

  if (keep && entry.first && entry.length < symbol->only_first.size() && symbol->only_first[entry.length] == 1)
    return false;

  // Where its derivation ends, and its current allocation: the lengths of its rules
  vector<unsigned int> &allocation = m_allocation;
  allocation.clear();

  vector<Entry>::size_type end = in_position + 1;
  for (; end < m_entries.size() && m_entries[end].depth > entry.depth; end++)
    if (m_entries[end].depth == entry.depth + 1)
      allocation.push_back(m_entries[end].length);

  Set_Path(in_position);

  bool advanced = false;
  unsigned int p = entry.choice;
  bool have_allocation = true;

  m_rebuilt.clear();

  while (p < symbol->productions.size())
  {
    const Forest_Symbol::Production &production = symbol->productions[p];

    if (have_allocation ? Forest::Next_Allocation(production, entry.length, allocation)
                        : Forest::First_Allocation(production, entry.length, allocation))
    {
      have_allocation = true;

      if (Append_Children(production, allocation, entry.depth + 1, m_rebuilt))
      {
        advanced = true;
        break;
      }

      continue;
    }

    p++;
    have_allocation = false;
  }

  if (keep && entry.first)
  {
    if (symbol->only_first.size() <= entry.length)
      symbol->only_first.resize(entry.length + 1, -1);
    symbol->only_first[entry.length] = advanced ? 0 : 1;
  }

  if (!advanced)
  {
    // Back to its first, unless it is there already
    if (entry.first)
      return false;

    m_rebuilt.clear();

    if (!m_path.empty())
      m_path.pop_back();
    Append_First(symbol, entry.length, entry.depth, m_rebuilt);
    assert(!m_rebuilt.empty());

    // Itself is included
    Replace(in_position, end);

    return false;
  }

  Replace(in_position + 1, end);

  m_entries[in_position].choice = p;
  m_entries[in_position].first = false;

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

// Put m_rebuilt in place of the entries from in_start to in_end

void Forest_Cursor::Replace(const vector<Entry>::size_type in_start, const vector<Entry>::size_type in_end)
{
  const vector<Entry>::size_type old_size = in_end - in_start;

  if (m_rebuilt.size() == old_size)
  {
    copy(m_rebuilt.begin(), m_rebuilt.end(), m_entries.begin() + in_start);
    return;
  }

  if (m_rebuilt.size() < old_size)
  {
    copy(m_rebuilt.begin(), m_rebuilt.end(), m_entries.begin() + in_start);
    m_entries.erase(m_entries.begin() + in_start + m_rebuilt.size(), m_entries.begin() + in_end);
    return;
  }

  copy(m_rebuilt.begin(), m_rebuilt.begin() + old_size, m_entries.begin() + in_start);
  m_entries.insert(m_entries.begin() + in_end, m_rebuilt.begin() + old_size, m_rebuilt.end());
}

//----------------------------------------------------------------------------------------------------------------------

bool Forest_Cursor::Reset(const Forest_Symbol *in_symbol, const unsigned int in_length)
{
  m_entries.clear();
  m_path.clear();

  const bool found = Append_First(in_symbol, in_length, 0, m_entries);

  m_first_changed = 0;
  Update_Offsets();

  return found;
}

//----------------------------------------------------------------------------------------------------------------------

// The next string is the next derivation in odometer order: the last rule of a production moves fastest. In preorder,
// that means trying each entry from the last one back: a leaf moves on to its next token, and a nonterminal to its next
// production or allocation once everything below it has gone back to its first. Everything after the entry that moves
// is back at its first.

bool Forest_Cursor::Next()
{
  for (vector<Entry>::size_type i = m_entries.size(); i > 0; i--)
  {
    Entry &entry = m_entries[i - 1];

    if (entry.tokens != nullptr)
    {
      if (entry.choice + 1 < entry.tokens->size())
      {
        entry.choice++;
        m_first_changed = i - 1;
        Update_Offsets();
        return true;
      }

      entry.choice = 0;
      continue;
    }

    if (Next_Alternative(i - 1))
    {
      m_first_changed = i - 1;
      Update_Offsets();
      return true;
    }
  }

  // Back at the first string
  m_first_changed = 0;
  Update_Offsets();
  return false;
}

//----------------------------------------------------------------------------------------------------------------------

void Forest_Cursor::Update_Offsets()
{
  string::size_type offset = 0;

  if (m_first_changed > 0 && m_first_changed <= m_entries.size())
  {
    const Entry &previous = m_entries[m_first_changed - 1];
    offset = previous.offset;

    if (previous.tokens != nullptr)
      offset += (*previous.tokens)[previous.choice].size() + 1;
  }

  for (vector<Entry>::size_type i = m_first_changed; i < m_entries.size(); i++)
  {
    Entry &entry = m_entries[i];
    entry.offset = offset;

    if (entry.tokens != nullptr)
      offset += (*entry.tokens)[entry.choice].size() + 1;
  }

  m_total_bytes = offset;
}

//----------------------------------------------------------------------------------------------------------------------

void Forest_Cursor::Append_Tokens(string &out_string) const
{
  for (vector<Entry>::const_iterator an_entry = m_entries.begin(); an_entry != m_entries.end(); an_entry++)
    if (an_entry->tokens != nullptr)
      Rule::Append_Token((*an_entry->tokens)[an_entry->choice], out_string);
}

//----------------------------------------------------------------------------------------------------------------------

void Forest_Cursor::Append_Changed_Tokens(string &out_string) const
{
  for (vector<Entry>::const_iterator an_entry = m_entries.begin() + m_first_changed; an_entry < m_entries.end();
       an_entry++)
    if (an_entry->tokens != nullptr)
      Rule::Append_Token((*an_entry->tokens)[an_entry->choice], out_string);
}

//----------------------------------------------------------------------------------------------------------------------

unsigned int Forest::Most_Occurrences(const vector<const Forest_Symbol *> &in_roots, const unsigned int in_length,
                                      const Forest_Symbol &in_terminal)
{
  typedef tuple<const Forest_Symbol *, unsigned int, vector<const Forest_Symbol *>> Key;
  static map<Key, unsigned int> known;

  const Key key(&in_terminal, in_length, in_roots);
  map<Key, unsigned int>::const_iterator found = known.find(key);
  if (found != known.end())
    return found->second;

  // The nonterminals that the roots can reach, each with a number. Asking for a root's symbol has already added the
  // productions of every symbol below it.
  vector<const Forest_Symbol *> nonterminals;
  map<const Forest_Symbol *, unsigned int> number;

  for (unsigned int i = 0; i < in_roots.size(); i++)
  {
    if (number.insert(make_pair(in_roots[i], (unsigned int)nonterminals.size())).second)
      nonterminals.push_back(in_roots[i]);
  }

  for (unsigned int i = 0; i < nonterminals.size(); i++)
  {
    const vector<Forest_Symbol::Production> &productions = nonterminals[i]->productions;
    for (unsigned int p = 0; p < productions.size(); p++)
    {
      for (unsigned int c = 0; c < productions[p].children.size(); c++)
      {
        const Forest_Symbol *child = productions[p].children[c];
        if (!child->is_terminal && number.insert(make_pair(child, (unsigned int)nonterminals.size())).second)
          nonterminals.push_back(child);
      }
    }
  }

  // most[n][l]: the most occurrences in a string of nonterminal n at length l, or -1 if it has none.
  // suffix[n][p][i][l]: the same for rules i and after of production p, with l in total. Both are filled one length at
  // a time, and at each length repeated until nothing changes, since a nonterminal can need itself at the same length.
  // That needs nothing else at that length, so it can't add occurrences, and the values only grow, up to l: the
  // repeats end.
  vector<vector<int>> most(nonterminals.size());
  vector<vector<vector<vector<int>>>> suffix(nonterminals.size());

  // Each rule's nonterminal number, or TERMINAL or THE_TERMINAL
  const int TERMINAL = -1, THE_TERMINAL = -2;
  vector<vector<vector<int>>> rule_numbers(nonterminals.size());

  for (unsigned int n = 0; n < nonterminals.size(); n++)
  {
    const vector<Forest_Symbol::Production> &productions = nonterminals[n]->productions;
    suffix[n].resize(productions.size());
    rule_numbers[n].resize(productions.size());

    for (unsigned int p = 0; p < productions.size(); p++)
    {
      const vector<const Forest_Symbol *> &children = productions[p].children;
      suffix[n][p].resize(children.size());

      for (unsigned int c = 0; c < children.size(); c++)
        rule_numbers[n][p].push_back(children[c] == &in_terminal ? THE_TERMINAL
                                     : children[c]->is_terminal ? TERMINAL
                                                                : (int)number[children[c]]);
    }
  }

  for (unsigned int length = 0; length <= in_length; length++)
  {
    for (unsigned int n = 0; n < nonterminals.size(); n++)
    {
      most[n].push_back(-1);
      for (unsigned int p = 0; p < suffix[n].size(); p++)
        for (unsigned int i = 0; i < suffix[n][p].size(); i++)
          suffix[n][p][i].push_back(-1);
    }

    bool changed = true;

    while (changed)
    {
      changed = false;

      for (unsigned int n = 0; n < nonterminals.size(); n++)
      {
        const vector<Forest_Symbol::Production> &productions = nonterminals[n]->productions;

        for (unsigned int p = 0; p < productions.size(); p++)
        {
          const vector<const Forest_Symbol *> &children = productions[p].children;

          for (unsigned int i = children.size(); i-- > 0;)
          {
            int best = suffix[n][p][i][length];

            for (unsigned int x = 0; x <= length; x++)
            {
              // A terminal is one token long
              const int rule_number = rule_numbers[n][p][i];
              const int here = rule_number == THE_TERMINAL ? (x == 1 ? 1 : -1)
                               : rule_number == TERMINAL   ? (x == 1 ? 0 : -1)
                                                           : most[rule_number][x];
              if (here < 0)
                continue;

              const int rest = i + 1 == children.size() ? (x == length ? 0 : -1) : suffix[n][p][i + 1][length - x];
              if (rest >= 0 && here + rest > best)
                best = here + rest;
            }

            suffix[n][p][i][length] = best;
          }

          const int total = children.empty() ? (length == 0 ? 0 : -1) : suffix[n][p][0][length];

          if (productions[p].Applies(length) && total > most[n][length])
          {
            most[n][length] = total;
            changed = true;
          }
        }
      }
    }
  }

  int result = 0;
  for (unsigned int i = 0; i < in_roots.size(); i++)
    result = max(result, most[number[in_roots[i]]][in_length]);

  known[key] = result;

  return result;
}
