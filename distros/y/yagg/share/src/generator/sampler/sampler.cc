#include "generator/sampler/sampler.h"
#include "generator/rule/rule.h"

#include <cassert>
#include <set>

template <typename Number> map<const Forest_Symbol *, vector<Number>> Sampler_Of<Number>::s_counts;
template <typename Number>
map<const Forest_Symbol::Production *, vector<vector<Number>>> Sampler_Of<Number>::s_suffixes;
template <typename Number> bool Sampler_Of<Number>::s_overflowed = false;
template <typename Number> map<const Forest_Symbol *, unsigned int> Sampler_Of<Number>::s_classes;
template <typename Number> map<const Forest_Symbol *, bool> Sampler_Of<Number>::s_has_equivalence;
template <typename Number> vector<const Forest_Symbol *> Sampler_Of<Number>::s_class_terminals;
template <typename Number>
map<const Forest_Symbol *, map<unsigned int, typename Sampler_Of<Number>::Counts_By_Occurrences>>
  Sampler_Of<Number>::s_tree_counts;
template <typename Number>
map<const Forest_Symbol::Production *,
    map<pair<unsigned int, unsigned int>, typename Sampler_Of<Number>::Counts_By_Occurrences>>
  Sampler_Of<Number>::s_tree_suffixes;
template <typename Number> map<const Forest_Symbol *, vector<vector<Number>>> Sampler_Of<Number>::s_completions;

//----------------------------------------------------------------------------------------------------------------------

static unsigned long long Mix(unsigned long long x)
{
  // splitmix64's finalizer
  x += 0x9e3779b97f4a7c15ULL;
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
  x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
  return x ^ (x >> 31);
}

//----------------------------------------------------------------------------------------------------------------------

Sample_Node::~Sample_Node()
{
  for (vector<Sample_Node *>::iterator a_child = children.begin(); a_child != children.end(); a_child++)
    delete *a_child;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number> Number Sampler_Of<Number>::Add(const Number &a, const Number &b)
{
  if (Count_Traits<Number>::bounded && Count_Traits<Number>::Maximum() - a < b)
  {
    s_overflowed = true;
    return Count_Traits<Number>::Maximum();
  }

  return a + b;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number> Number Sampler_Of<Number>::Multiply(const Number &a, const Number &b)
{
  if (Count_Traits<Number>::bounded && a != 0 && b > Count_Traits<Number>::Maximum() / a)
  {
    s_overflowed = true;
    return Count_Traits<Number>::Maximum();
  }

  return a * b;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
bool Sampler_Of<Number>::Has_Strings(const Forest_Symbol::Production &in_production, const unsigned int in_index,
                                     const unsigned int in_child_length, const unsigned int in_length)
{
  return Forest::Has_Strings(*in_production.children[in_index], in_child_length)
    && Forest::Suffix_Has_Strings(in_production, in_index + 1, in_length - in_child_length);
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
Number Sampler_Of<Number>::Plain_Count(const Forest_Symbol &in_symbol, const unsigned int in_length)
{
  // Once a count is too big, the sample can't be taken: stop counting, so that a long length doesn't take long to find
  // that out
  if (s_overflowed)
    return Count_Traits<Number>::Maximum();

  vector<Number> &known = s_counts[&in_symbol];
  if (in_length < known.size() && known[in_length] != 0)
    return known[in_length] - 1;

  // A nonterminal that needs itself at the same length gets no strings that way, as when the generator searches.
  // Without a same-length cycle (which the sampler refuses) this never happens.
  static set<pair<const Forest_Symbol *, unsigned int>> in_progress;
  const pair<const Forest_Symbol *, unsigned int> key(&in_symbol, in_length);

  if (in_progress.count(key))
    return 0;

  Number count = 0;

  if (in_symbol.is_terminal)
  {
    count = in_symbol.Terminal_Tokens(in_length).size();
  }
  else
  {
    in_progress.insert(key);

    for (vector<Forest_Symbol::Production>::const_iterator a_production = in_symbol.productions.begin();
         a_production != in_symbol.productions.end(); a_production++)
      if (a_production->Applies(in_length))
        count = Add(count, Suffix(*a_production, 0, in_length));

    in_progress.erase(key);
  }

  if (count == Count_Traits<Number>::Maximum())
    s_overflowed = true;

  // s_counts may have grown while counting the productions
  vector<Number> &memo = s_counts[&in_symbol];
  if (memo.size() <= in_length)
    memo.resize(in_length + 1, 0);
  memo[in_length] = count == Count_Traits<Number>::Maximum() ? Count_Traits<Number>::Maximum() : count + 1;

  return count;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
Number Sampler_Of<Number>::Suffix(const Forest_Symbol::Production &in_production, const unsigned int in_index,
                                  const unsigned int in_length)
{
  const unsigned int rules = in_production.children.size();

  if (in_index == rules)
    return in_length == 0 ? 1 : 0;

  if (s_overflowed)
    return Count_Traits<Number>::Maximum();

  vector<vector<Number>> &all = s_suffixes[&in_production];
  if (all.size() < rules)
    all.resize(rules);

  if (in_length < all[in_index].size() && all[in_index][in_length] != 0)
    return all[in_index][in_length] - 1;

  const Forest_Symbol &child = *in_production.children[in_index];

  Number suffix = 0;

  for (unsigned int length = 0; length <= in_length; length++)
  {
    if (!Has_Strings(in_production, in_index, length, in_length))
      continue;

    const Number child_count = Plain_Count(child, length);
    if (child_count == 0)
      continue;

    const Number rest = Suffix(in_production, in_index + 1, in_length - length);
    if (rest != 0)
      suffix = Add(suffix, Multiply(child_count, rest));
  }

  if (suffix == Count_Traits<Number>::Maximum())
    s_overflowed = true;

  // s_suffixes may have grown while counting
  vector<Number> &memo = s_suffixes[&in_production][in_index];
  if (memo.size() <= in_length)
    memo.resize(in_length + 1, 0);
  memo[in_length] = suffix == Count_Traits<Number>::Maximum() ? Count_Traits<Number>::Maximum() : suffix + 1;

  return suffix;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
void Sampler_Of<Number>::Plain_Unrank_Into(Sample_Node &out_node, const Forest_Symbol &in_symbol,
                                           const unsigned int in_length, Number in_index)
{
  out_node.symbol = &in_symbol;
  out_node.length = in_length;

  if (in_symbol.is_terminal)
  {
    assert(in_index < in_symbol.Terminal_Tokens(in_length).size());
    out_node.token = To_Unsigned(in_index);
    return;
  }

  for (unsigned int p = 0; p < in_symbol.productions.size(); p++)
  {
    const Forest_Symbol::Production &production = in_symbol.productions[p];

    if (!production.Applies(in_length))
      continue;

    const Number production_count = Suffix(production, 0, in_length);

    if (in_index >= production_count)
    {
      in_index -= production_count;
      continue;
    }

    out_node.production = p;

    // Split the index among the rules: for each rule in turn, the blocks for each of its lengths, then within a block
    // the rule's own index and the index of the rules after it
    unsigned int remaining = in_length;

    for (unsigned int i = 0; i < production.children.size(); i++)
    {
      const Forest_Symbol &child = *production.children[i];

      for (unsigned int length = 0; length <= remaining; length++)
      {
        // As in Suffix, the rules after this one are counted only at the lengths that this one has derivations for.
        // Counting them at the others can overflow, though no derivation has those lengths, and an overflow stops all
        // counting.
        const Number child_count = Plain_Count(child, length);
        if (child_count == 0)
          continue;

        const Number rest = Suffix(production, i + 1, remaining - length);
        const Number block = rest == 0 ? 0 : Multiply(child_count, rest);

        if (in_index >= block)
        {
          in_index -= block;
          continue;
        }

        out_node.allocation.push_back(length);
        out_node.children.push_back(new Sample_Node);
        Plain_Unrank_Into(*out_node.children.back(), child, length, in_index / rest);
        in_index %= rest;
        remaining -= length;
        break;
      }
    }

    assert(remaining == 0 && in_index == 0);
    return;
  }

  assert(false);
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number> void Sampler_Of<Number>::Prepare(const Forest_Symbol &in_symbol)
{
  if (s_has_equivalence.count(&in_symbol))
    return;

  // Every symbol reachable from this one, each once
  vector<const Forest_Symbol *> symbols(1, &in_symbol);
  s_has_equivalence[&in_symbol] = false;

  for (unsigned int i = 0; i < symbols.size(); i++)
  {
    const Forest_Symbol &symbol = *symbols[i];

    if (symbol.is_equivalence)
    {
      s_has_equivalence[&symbol] = true;

      if (!s_classes.count(&symbol))
      {
        const unsigned int number = s_classes.size();
        s_classes[&symbol] = number;
        s_class_terminals.push_back(&symbol);
      }
    }

    for (vector<Forest_Symbol::Production>::const_iterator a_production = symbol.productions.begin();
         a_production != symbol.productions.end(); a_production++)
      for (vector<const Forest_Symbol *>::const_iterator a_child = a_production->children.begin();
           a_child != a_production->children.end(); a_child++)
        if (!s_has_equivalence.count(*a_child))
        {
          s_has_equivalence[*a_child] = false;
          symbols.push_back(*a_child);
        }
  }

  // A symbol has an equivalence terminal below it if one of its rules does
  bool changed = true;
  while (changed)
  {
    changed = false;

    for (unsigned int i = 0; i < symbols.size(); i++)
    {
      const Forest_Symbol &symbol = *symbols[i];
      if (s_has_equivalence[&symbol])
        continue;

      for (vector<Forest_Symbol::Production>::const_iterator a_production = symbol.productions.begin();
           a_production != symbol.productions.end() && !s_has_equivalence[&symbol]; a_production++)
        for (vector<const Forest_Symbol *>::const_iterator a_child = a_production->children.begin();
             a_child != a_production->children.end(); a_child++)
          if (s_has_equivalence[*a_child])
          {
            s_has_equivalence[&symbol] = true;
            changed = true;
            break;
          }
    }
  }
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number> bool Sampler_Of<Number>::Has_Equivalence(const Forest_Symbol &in_symbol)
{
  typename map<const Forest_Symbol *, bool>::const_iterator found = s_has_equivalence.find(&in_symbol);
  return found != s_has_equivalence.end() && found->second;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
Number Sampler_Of<Number>::Count(const Forest_Symbol &in_symbol, const unsigned int in_length)
{
  Prepare(in_symbol);

  if (!Has_Equivalence(in_symbol))
    return Plain_Count(in_symbol, in_length);

  // Each tree gives one string for each way of giving values to its equivalence terminals, up to renaming
  const Counts_By_Occurrences &counts = Count_Trees(in_symbol, in_length);

  Number total = 0;

  for (typename Counts_By_Occurrences::const_iterator a_count = counts.begin(); a_count != counts.end(); a_count++)
    total = Add(total, Multiply(a_count->second, Value_Choices(a_count->first)));

  return total;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
typename Sampler_Of<Number>::Occurrences Sampler_Of<Number>::Plus(const Occurrences &a, const Occurrences &b)
{
  Occurrences sum(a.size() > b.size() ? a : b);
  const Occurrences &other = a.size() > b.size() ? b : a;
  for (unsigned int c = 0; c < other.size(); c++)
    sum[c] += other[c];
  return sum;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
bool Sampler_Of<Number>::Minus(const Occurrences &a, const Occurrences &b, Occurrences &out_difference)
{
  if (b.size() > a.size())
    return false;

  out_difference = a;

  for (unsigned int c = 0; c < b.size(); c++)
  {
    if (b[c] > a[c])
      return false;
    out_difference[c] -= b[c];
  }

  // No trailing zeros, so that equal occurrences are equal keys
  while (!out_difference.empty() && out_difference.back() == 0)
    out_difference.pop_back();

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
const typename Sampler_Of<Number>::Counts_By_Occurrences &Sampler_Of<Number>::Count_Trees(
  const Forest_Symbol &in_symbol, const unsigned int in_length)
{
  static const Counts_By_Occurrences none;

  map<unsigned int, Counts_By_Occurrences> &known = s_tree_counts[&in_symbol];
  typename map<unsigned int, Counts_By_Occurrences>::iterator found = known.find(in_length);
  if (found != known.end())
    return found->second;

  // A nonterminal that needs itself at the same length gets no strings that way, as in Plain_Count
  static set<pair<const Forest_Symbol *, unsigned int>> in_progress;
  const pair<const Forest_Symbol *, unsigned int> key(&in_symbol, in_length);

  if (in_progress.count(key))
    return none;

  Counts_By_Occurrences counts;

  if (s_overflowed)
  {
    // Counting is over; any answer will do
  }
  else if (!Has_Equivalence(in_symbol))
  {
    const Number count = Plain_Count(in_symbol, in_length);
    if (count != 0)
      counts[Occurrences()] = count;
  }
  else if (in_symbol.is_terminal)
  {
    // An equivalence terminal, which is one occurrence of its class
    if (in_length == 1 && in_symbol.Equivalence_Values(1) > 0)
    {
      Occurrences one(s_classes[&in_symbol] + 1, 0);
      one.back() = 1;
      counts[one] = 1;
    }
  }
  else
  {
    in_progress.insert(key);

    for (vector<Forest_Symbol::Production>::const_iterator a_production = in_symbol.productions.begin();
         a_production != in_symbol.productions.end(); a_production++)
    {
      if (!a_production->Applies(in_length) || !Forest::Suffix_Has_Strings(*a_production, 0, in_length))
        continue;

      const Counts_By_Occurrences &production_counts = Suffix_Trees(*a_production, 0, in_length);

      for (typename Counts_By_Occurrences::const_iterator a_count = production_counts.begin();
           a_count != production_counts.end(); a_count++)
        counts[a_count->first] = Add(counts[a_count->first], a_count->second);
    }

    in_progress.erase(key);
  }

  return s_tree_counts[&in_symbol][in_length] = counts;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
const typename Sampler_Of<Number>::Counts_By_Occurrences &Sampler_Of<Number>::Suffix_Trees(
  const Forest_Symbol::Production &in_production, const unsigned int in_index, const unsigned int in_length)
{
  const pair<unsigned int, unsigned int> key(in_index, in_length);

  map<pair<unsigned int, unsigned int>, Counts_By_Occurrences> &known = s_tree_suffixes[&in_production];
  typename map<pair<unsigned int, unsigned int>, Counts_By_Occurrences>::iterator found = known.find(key);
  if (found != known.end())
    return found->second;

  Counts_By_Occurrences counts;

  if (in_index == in_production.children.size())
  {
    if (in_length == 0)
      counts[Occurrences()] = 1;
  }
  else if (!s_overflowed)
  {
    const Forest_Symbol &child = *in_production.children[in_index];

    for (unsigned int length = 0; length <= in_length; length++)
    {
      if (!Has_Strings(in_production, in_index, length, in_length))
        continue;

      // References stay valid while computing the rest adds to the maps they are in, since a map's elements don't move
      const Counts_By_Occurrences &child_counts = Count_Trees(child, length);
      if (child_counts.empty())
        continue;

      const Counts_By_Occurrences &rest_counts = Suffix_Trees(in_production, in_index + 1, in_length - length);

      for (typename Counts_By_Occurrences::const_iterator a_child_count = child_counts.begin();
           a_child_count != child_counts.end(); a_child_count++)
        for (typename Counts_By_Occurrences::const_iterator a_rest_count = rest_counts.begin();
             a_rest_count != rest_counts.end(); a_rest_count++)
        {
          Number &count = counts[Plus(a_child_count->first, a_rest_count->first)];
          count = Add(count, Multiply(a_child_count->second, a_rest_count->second));
        }
    }
  }

  return s_tree_suffixes[&in_production][key] = counts;
}

//----------------------------------------------------------------------------------------------------------------------

// The values of a class's occurrences, in order, up to renaming, are numbered by restricted growth strings: each
// occurrence takes one of the values the ones before it use, or the next value, if the terminal has one. This is how
// the generator itself tries them.
template <typename Number>
Number Sampler_Of<Number>::Completions(const Forest_Symbol &in_terminal, const unsigned int in_remaining,
                                       const unsigned int in_used)
{
  if (in_remaining == 0)
    return 1;

  vector<vector<Number>> &known = s_completions[&in_terminal];
  if (known.size() <= in_remaining)
    known.resize(in_remaining + 1);

  if (in_used < known[in_remaining].size() && known[in_remaining][in_used] != 0)
    return known[in_remaining][in_used] - 1;

  Number count = Multiply(in_used, Completions(in_terminal, in_remaining - 1, in_used));

  if (in_terminal.Equivalence_Values(in_used + 1) > in_used)
    count = Add(count, Completions(in_terminal, in_remaining - 1, in_used + 1));

  vector<Number> &memo = s_completions[&in_terminal][in_remaining];
  if (memo.size() <= in_used)
    memo.resize(in_used + 1, 0);
  memo[in_used] = count == Count_Traits<Number>::Maximum() ? Count_Traits<Number>::Maximum() : count + 1;

  return count;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number> Number Sampler_Of<Number>::Value_Choices(const Occurrences &in_occurrences)
{
  Number choices = 1;

  for (unsigned int c = 0; c < in_occurrences.size(); c++)
    if (in_occurrences[c] > 0)
      choices = Multiply(choices, Completions(*s_class_terminals[c], in_occurrences[c], 0));
  return choices;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
static Number Count_For(const map<vector<unsigned int>, Number> &in_counts, const vector<unsigned int> &in_occurrences)
{
  typename map<vector<unsigned int>, Number>::const_iterator found = in_counts.find(in_occurrences);
  return found == in_counts.end() ? 0 : found->second;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
Sample_Node *Sampler_Of<Number>::Unrank(const Forest_Symbol &in_symbol, const unsigned int in_length, Number in_index)
{
  Prepare(in_symbol);

  Sample_Node *node = new Sample_Node;

  if (!Has_Equivalence(in_symbol))
  {
    Plain_Unrank_Into(*node, in_symbol, in_length, in_index);
    return node;
  }

  // The derivations are numbered by their occurrences of each class, then by tree, then by the values of the
  // occurrences
  const Counts_By_Occurrences &counts = Count_Trees(in_symbol, in_length);

  for (typename Counts_By_Occurrences::const_iterator a_count = counts.begin(); a_count != counts.end(); a_count++)
  {
    const Number choices = Value_Choices(a_count->first);
    const Number block = Multiply(a_count->second, choices);

    if (in_index >= block)
    {
      in_index -= block;
      continue;
    }

    Unrank_Into(*node, in_symbol, in_length, a_count->first, in_index / choices);

    vector<vector<Sample_Node *>> occurrences(s_class_terminals.size());
    Collect_Occurrences(node, occurrences);

    Number values = in_index % choices;

    for (unsigned int c = 0; c < occurrences.size(); c++)
    {
      if (occurrences[c].empty())
        continue;

      const Forest_Symbol &terminal = *s_class_terminals[c];
      const unsigned int k = occurrences[c].size();
      const Number class_choices = Completions(terminal, k, 0);
      Number index = values % class_choices;
      values /= class_choices;

      // The values in use are tokens 0 to used - 1, and the next one is token used, in the order the terminal offers
      // them
      unsigned int used = 0;

      for (unsigned int i = 0; i < k; i++)
      {
        const Number each = Completions(terminal, k - i - 1, used);
        const Number reuse = Multiply(used, each);

        if (index < reuse)
        {
          occurrences[c][i]->token = To_Unsigned(index / each);
          index %= each;
        }
        else
        {
          index -= reuse;
          occurrences[c][i]->token = used;
          used++;
        }
      }

      assert(index == 0);
    }

    return node;
  }

  assert(false);
  return node;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
void Sampler_Of<Number>::Collect_Occurrences(Sample_Node *in_node, vector<vector<Sample_Node *>> &io_occurrences)
{
  if (in_node->symbol->is_terminal)
  {
    if (in_node->symbol->is_equivalence)
      io_occurrences[s_classes[in_node->symbol]].push_back(in_node);
    return;
  }

  for (vector<Sample_Node *>::const_iterator a_child = in_node->children.begin(); a_child != in_node->children.end();
       a_child++)
    Collect_Occurrences(*a_child, io_occurrences);
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
void Sampler_Of<Number>::Unrank_Into(Sample_Node &out_node, const Forest_Symbol &in_symbol,
                                     const unsigned int in_length, const Occurrences &in_occurrences, Number in_index)
{
  if (!Has_Equivalence(in_symbol))
  {
    assert(in_occurrences.empty());
    Plain_Unrank_Into(out_node, in_symbol, in_length, in_index);
    return;
  }

  out_node.symbol = &in_symbol;
  out_node.length = in_length;

  // An equivalence terminal's token is set from its class's values later
  if (in_symbol.is_terminal)
    return;

  for (unsigned int p = 0; p < in_symbol.productions.size(); p++)
  {
    const Forest_Symbol::Production &production = in_symbol.productions[p];

    if (!production.Applies(in_length) || !Forest::Suffix_Has_Strings(production, 0, in_length))
      continue;

    const Number production_count = Count_For(Suffix_Trees(production, 0, in_length), in_occurrences);

    if (in_index >= production_count)
    {
      in_index -= production_count;
      continue;
    }

    out_node.production = p;

    // For each rule in turn: blocks for each of its lengths and the occurrences it has, then within a block the rule's
    // own index and the index of the rules after it
    unsigned int remaining = in_length;
    Occurrences remaining_occurrences(in_occurrences);

    for (unsigned int i = 0; i < production.children.size(); i++)
    {
      const Forest_Symbol &child = *production.children[i];
      bool found = false;

      for (unsigned int length = 0; length <= remaining && !found; length++)
      {
        if (!Has_Strings(production, i, length, remaining))
          continue;

        const Counts_By_Occurrences &child_counts = Count_Trees(child, length);

        for (typename Counts_By_Occurrences::const_iterator a_child_count = child_counts.begin();
             a_child_count != child_counts.end(); a_child_count++)
        {
          Occurrences rest_occurrences;

          if (!Minus(remaining_occurrences, a_child_count->first, rest_occurrences))
            continue;

          const Number rest = Count_For(Suffix_Trees(production, i + 1, remaining - length), rest_occurrences);
          const Number block = Multiply(a_child_count->second, rest);

          if (in_index >= block)
          {
            in_index -= block;
            continue;
          }

          out_node.allocation.push_back(length);
          out_node.children.push_back(new Sample_Node);
          Unrank_Into(*out_node.children.back(), child, length, a_child_count->first, in_index / rest);
          in_index %= rest;
          remaining -= length;
          remaining_occurrences = rest_occurrences;
          found = true;
          break;
        }
      }

      assert(found);
    }

    assert(remaining == 0 && in_index == 0 && remaining_occurrences.empty());
    return;
  }

  assert(false);
}

//----------------------------------------------------------------------------------------------------------------------

void Sampler::Append_Tokens(const Sample_Node *in_node, string &out_string)
{
  if (in_node->symbol->is_terminal)
  {
    Rule::Append_Token(in_node->symbol->Terminal_Tokens(in_node->length)[in_node->token], out_string);
    return;
  }

  for (vector<Sample_Node *>::const_iterator a_child = in_node->children.begin(); a_child != in_node->children.end();
       a_child++)
    Append_Tokens(*a_child, out_string);
}

//----------------------------------------------------------------------------------------------------------------------

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
Sample_Permutation<Number>::Sample_Permutation(const Number in_size, const unsigned long long in_seed) : m_size(in_size)
{
  unsigned int bits = 0;

  for (Number largest = in_size > 0 ? Number(in_size - 1) : Number(0); largest != 0; largest >>= 1)
    bits++;

  m_half_bits = (bits + 1) / 2;
  if (m_half_bits == 0)
    m_half_bits = 1;

  m_mask = (Number(1) << m_half_bits) - 1;

  unsigned long long state = in_seed;

  for (unsigned int i = 0; i < ROUNDS; i++)
  {
    state = Mix(state);
    m_keys[i] = state;
  }
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number>
Number Sample_Permutation<Number>::Round(const Number &in_right, const unsigned long long in_key) const
{
  if (m_half_bits <= 64)
    return Count_Traits<Number>::From_64_Bits(Mix(Low_64_Bits(in_right) ^ in_key)) & m_mask;

  // Wider halves, which only GMP counts have: hash the half 64 bits at a time, then draw as many bits as it has from
  // the hash
  unsigned long long hash = in_key;
  Number rest = in_right;

  for (unsigned int bits = 0; bits < m_half_bits; bits += 64)
  {
    hash = Mix(hash ^ Low_64_Bits(rest));
    rest >>= 64;
  }

  Number result = 0;

  for (unsigned int bits = 0, chunk = 1; bits < m_half_bits; bits += 64, chunk++)
    result = (result << 64) | Count_Traits<Number>::From_64_Bits(Mix(hash ^ (chunk * 0x9e3779b97f4a7c15ULL)));

  return result & m_mask;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number> Number Sample_Permutation<Number>::Encrypt(const Number in_value) const
{
  Number left = in_value >> m_half_bits;
  Number right = in_value & m_mask;

  for (unsigned int i = 0; i < ROUNDS; i++)
  {
    const Number next = left ^ Round(right, m_keys[i]);
    left = right;
    right = next;
  }

  return (left << m_half_bits) | right;
}

//----------------------------------------------------------------------------------------------------------------------

template <typename Number> Number Sample_Permutation<Number>::operator()(const Number in_position) const
{
  assert(in_position < m_size);

  // Walk the cycle until it comes back into range. The network permutes all 2 * m_half_bits bit values, so this
  // permutes those below m_size.
  Number value = in_position;

  do
    value = Encrypt(value);
  while (value >= m_size);

  return value;
}

//----------------------------------------------------------------------------------------------------------------------

string To_String(Sample_Count_128 in_count)
{
  if (in_count == 0)
    return "0";

  string digits;

  while (in_count != 0)
  {
    digits.insert(digits.begin(), char('0' + (unsigned int)(in_count % 10)));
    in_count /= 10;
  }

  return digits;
}

#ifdef YAGG_GMP
//----------------------------------------------------------------------------------------------------------------------

string To_String(const mpz_class &in_count)
{
  return in_count.get_str();
}
#endif

//----------------------------------------------------------------------------------------------------------------------

template class Sampler_Of<Sample_Count_128>;
template class Sample_Permutation<Sample_Count_128>;
#ifdef YAGG_GMP
template class Sampler_Of<mpz_class>;
template class Sample_Permutation<mpz_class>;
#endif
