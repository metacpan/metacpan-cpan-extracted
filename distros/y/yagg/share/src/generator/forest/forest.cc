#include "generator/forest/forest.h"
#include <cassert>

using namespace std;

vector< pair<type_index,unsigned int> > Forest::s_building;
vector< pair<type_index,unsigned int> >::size_type Forest::s_lowest_cut =
  (vector< pair<type_index,unsigned int> >::size_type) -1;

static unsigned long s_node_count = 0;
static unsigned long s_alternative_count = 0;

// ---------------------------------------------------------------------------

static uint64_t Saturating_Add(const uint64_t a, const uint64_t b)
{
  return a > UINT64_MAX - b ? UINT64_MAX : a + b;
}

static uint64_t Saturating_Multiply(const uint64_t a, const uint64_t b)
{
  if (a == 0 || b == 0)
    return 0;

  return a > UINT64_MAX / b ? UINT64_MAX : a * b;
}

// ---------------------------------------------------------------------------

bool Forest::Enter(const type_index &in_type, const unsigned int in_length,
  Frame &out_frame)
{
  const pair<type_index,unsigned int> key(in_type, in_length);

  for (vector< pair<type_index,unsigned int> >::size_type i = 0;
       i < s_building.size(); i++)
  {
    if (s_building[i] == key)
    {
      if (i < s_lowest_cut)
        s_lowest_cut = i;

      return false;
    }
  }

  out_frame.depth = s_building.size();
  out_frame.saved_cut = s_lowest_cut;

  s_lowest_cut = (vector< pair<type_index,unsigned int> >::size_type) -1;
  s_building.push_back(key);

  return true;
}

// ---------------------------------------------------------------------------

bool Forest::Leave(const Frame &in_frame)
{
  s_building.pop_back();

  // Cut at a nonterminal being built outside this one: this node depends on
  // that, and the cut carries on outward
  const bool keep = s_lowest_cut >= in_frame.depth;

  if (keep)
    s_lowest_cut = in_frame.saved_cut;
  else if (in_frame.saved_cut < s_lowest_cut)
    s_lowest_cut = in_frame.saved_cut;

  return keep;
}

// ---------------------------------------------------------------------------

void Forest::Finish(Forest_Node &io_node)
{
  if (io_node.alternatives.empty())
    return;

  for (vector<Forest_Node::Alternative>::const_iterator an_alternative =
         io_node.alternatives.begin();
       an_alternative != io_node.alternatives.end(); an_alternative++)
    if (an_alternative->children.size() != 1 ||
        !an_alternative->children[0]->is_terminal)
      return;

  vector<string> tokens;
  for (vector<Forest_Node::Alternative>::const_iterator an_alternative =
         io_node.alternatives.begin();
       an_alternative != io_node.alternatives.end(); an_alternative++)
  {
    const vector<string> &child_tokens =
      an_alternative->children[0]->tokens;
    tokens.insert(tokens.end(), child_tokens.begin(), child_tokens.end());
  }

  io_node.alternatives.clear();
  io_node.tokens.swap(tokens);
  io_node.is_terminal = true;
}

// ---------------------------------------------------------------------------

const Forest_Node* Forest::Empty()
{
  static Forest_Node empty;

  return &empty;
}

// ---------------------------------------------------------------------------

Forest_Node* Forest::New_Node()
{
  s_node_count++;

  return new Forest_Node;
}

// ---------------------------------------------------------------------------

const Forest_Node* Forest::Terminal_Node(const vector<string> &in_tokens)
{
  Forest_Node *node = New_Node();

  node->is_terminal = true;
  node->tokens = in_tokens;
  node->count = in_tokens.size();

  return node;
}

// ---------------------------------------------------------------------------

void Forest::Add_Production(Forest_Node &io_node, const unsigned int in_length,
  const Child_Getter *in_children, const unsigned int in_child_count)
{
  // An empty production has one string, at length 0
  if (in_child_count == 0)
  {
    if (in_length == 0)
    {
      Forest_Node::Alternative alternative;
      alternative.count = 1;
      io_node.alternatives.push_back(alternative);
      io_node.count = Saturating_Add(io_node.count, 1);
      s_alternative_count++;
    }

    return;
  }

  // The allocations in the order Rule_List tries them: all of the length to
  // the first rule, then moved toward the last rule like an odometer (see
  // Rule_List::Increment_Allocation)
  vector<unsigned int> allocations(in_child_count, 0);
  allocations[0] = in_length;

  vector<const Forest_Node*> children(in_child_count);

  while (true)
  {
    uint64_t count = 1;

    for (unsigned int i = 0; i < in_child_count; i++)
    {
      children[i] = in_children[i](allocations[i]);
      count = Saturating_Multiply(count, children[i]->count);

      if (count == 0)
        break;
    }

    if (count > 0)
    {
      Forest_Node::Alternative alternative;
      alternative.children = children;
      alternative.count = count;
      io_node.alternatives.push_back(alternative);
      io_node.count = Saturating_Add(io_node.count, count);
      s_alternative_count++;
    }

    // Next allocation
    const unsigned int last = in_child_count - 1;
    const unsigned int last_allocation = allocations[last];

    if (last_allocation == in_length)
      break;

    allocations[last] = 0;

    unsigned int i = last;
    do
    {
      assert(i > 0);
      i--;
    } while (allocations[i] == 0);

    allocations[i]--;
    allocations[i + 1] = last_allocation + 1;
  }
}

// ---------------------------------------------------------------------------

unsigned long Forest::Node_Count()
{
  return s_node_count;
}

// ---------------------------------------------------------------------------

unsigned long Forest::Alternative_Count()
{
  return s_alternative_count;
}

// ---------------------------------------------------------------------------

void Forest_Cursor::Append_First(const Forest_Node *in_node,
  const unsigned int in_depth, vector<Entry> &out)
{
  Entry entry;
  entry.node = in_node;
  entry.choice = 0;
  entry.depth = in_depth;
  entry.offset = 0;
  out.push_back(entry);

  if (in_node->is_terminal)
    return;

  const vector<const Forest_Node*> &children =
    in_node->alternatives[0].children;

  for (vector<const Forest_Node*>::const_iterator a_child = children.begin();
       a_child != children.end(); a_child++)
    Append_First(*a_child, in_depth + 1, out);
}

// ---------------------------------------------------------------------------

void Forest_Cursor::Reset(const Forest_Node *in_node)
{
  assert(in_node->count > 0);

  m_entries.clear();
  Append_First(in_node, 0, m_entries);
  m_first_changed = 0;
  Update_Offsets();
}

// ---------------------------------------------------------------------------

// The next string is the next derivation in odometer order: the last rule
// of a production moves fastest. In preorder, that means trying each entry
// from the last one back: a terminal moves on to its next token, and a node
// to its next alternative once everything below it has gone back to its
// first. Everything after the entry that moves is back at its first.

bool Forest_Cursor::Next()
{
  for (vector<Entry>::size_type i = m_entries.size(); i > 0; i--)
  {
    Entry &entry = m_entries[i - 1];
    const Forest_Node *node = entry.node;

    if (node->is_terminal)
    {
      if (entry.choice + 1 < node->tokens.size())
      {
        entry.choice++;
        m_first_changed = i - 1;
        Update_Offsets();
        return true;
      }

      entry.choice = 0;
      continue;
    }

    if (entry.choice + 1 < node->alternatives.size())
    {
      Choose(i - 1, entry.choice + 1);
      m_first_changed = i;
      Update_Offsets();
      return true;
    }

    if (entry.choice != 0)
      Choose(i - 1, 0);
  }

  // Back at the first string
  m_first_changed = 0;
  Update_Offsets();
  return false;
}

// ---------------------------------------------------------------------------

vector<Forest_Cursor::Entry>::size_type Forest_Cursor::Derivation_End(
  const vector<Entry>::size_type in_position) const
{
  const unsigned int depth = m_entries[in_position].depth;

  vector<Entry>::size_type end = in_position + 1;
  while (end < m_entries.size() && m_entries[end].depth > depth)
    end++;

  return end;
}

// ---------------------------------------------------------------------------

void Forest_Cursor::Update_Offsets()
{
  string::size_type offset = 0;

  if (m_first_changed > 0 && m_first_changed <= m_entries.size())
  {
    const Entry &previous = m_entries[m_first_changed - 1];
    offset = previous.offset;
    if (previous.node->is_terminal)
      offset += previous.node->tokens[previous.choice].size() + 1;
  }

  for (vector<Entry>::size_type i = m_first_changed; i < m_entries.size(); i++)
  {
    Entry &entry = m_entries[i];
    entry.offset = offset;
    if (entry.node->is_terminal)
      offset += entry.node->tokens[entry.choice].size() + 1;
  }

  m_total_bytes = offset;
}

// ---------------------------------------------------------------------------

// Replace the derivation below in_position with the first one of the given
// alternative

void Forest_Cursor::Choose(const vector<Entry>::size_type in_position,
  const unsigned int in_choice)
{
  const unsigned int depth = m_entries[in_position].depth;
  const Forest_Node *node = m_entries[in_position].node;

  const vector<Entry>::size_type end = Derivation_End(in_position);

  m_rebuilt.clear();

  const vector<const Forest_Node*> &children =
    node->alternatives[in_choice].children;
  for (vector<const Forest_Node*>::const_iterator a_child = children.begin();
       a_child != children.end(); a_child++)
    Append_First(*a_child, depth + 1, m_rebuilt);

  vector<Entry>::iterator first_child = m_entries.begin() + in_position + 1;
  const vector<Entry>::size_type old_children = end - in_position - 1;
  const vector<Entry>::size_type new_children = m_rebuilt.size();
  const vector<Entry>::size_type common =
    old_children < new_children ? old_children : new_children;

  copy(m_rebuilt.begin(), m_rebuilt.begin() + common, first_child);

  if (new_children > old_children)
    m_entries.insert(first_child + common, m_rebuilt.begin() + common,
      m_rebuilt.end());
  else if (new_children < old_children)
    m_entries.erase(first_child + common, first_child + old_children);

  m_entries[in_position].choice = in_choice;
}

// ---------------------------------------------------------------------------

void Forest_Cursor::Append_Tokens(string &out_string) const
{
  for (vector<Entry>::const_iterator an_entry = m_entries.begin();
       an_entry != m_entries.end(); an_entry++)
    if (an_entry->node->is_terminal)
      Rule::Append_Token(an_entry->node->tokens[an_entry->choice],
        out_string);
}

// ---------------------------------------------------------------------------

void Forest_Cursor::Append_Changed_Tokens(string &out_string) const
{
  for (vector<Entry>::const_iterator an_entry =
         m_entries.begin() + m_first_changed;
       an_entry < m_entries.end(); an_entry++)
    if (an_entry->node->is_terminal)
      Rule::Append_Token(an_entry->node->tokens[an_entry->choice],
        out_string);
}
