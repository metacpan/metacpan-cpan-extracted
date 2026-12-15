#include <iostream>
#include <typeinfo>
#include <cassert>

#ifdef SHORT_RULE_TRACE
#include "generator/utility/utility.h"
#endif // SHORT_RULE_TRACE

#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
#include "generator/allocations/allocations_cache.h"
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

using namespace std;

#include "generator/rule_list/rule_list.h"
#include "generator/rule/rule.h"
#include "generator/checkpoint/checkpoint.h"
#include "generator/sampler/sampler.h"

//----------------------------------------------------------------------------------------------------------------------

Rule_List* Rule_List::CURRENTLY_ACTIVE_RULE_LIST;

//----------------------------------------------------------------------------------------------------------------------

const void *Rule_List::Cache_Key() const
{
  if (m_cache_key != nullptr)
    return m_cache_key;

  return typeid(*this).name();
}

//----------------------------------------------------------------------------------------------------------------------

Rule_List::Rule_List() : m_action_live(false), m_skip_disabled(false), m_sample(nullptr), m_production_number(0),
                         m_cache_key(nullptr)
{
#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
  m_cache_entry = nullptr;
  m_replaying_allocations = false;
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION
}

//----------------------------------------------------------------------------------------------------------------------

Rule_List::~Rule_List()
{
  const_iterator a_rule;

  for (a_rule = begin(); a_rule != end(); a_rule++)
  {
    delete *a_rule;
  }
}

//----------------------------------------------------------------------------------------------------------------------

// Resets the rule list for a new maximum length.

void Rule_List::Initialize(const unsigned int in_allowed_length, const Rule* in_previous_rule)
{
  m_allowed_length = in_allowed_length;
  m_previous_rule = in_previous_rule;
  m_first_string = true;
  m_needs_reset = true;

  // An action still in effect here would never be undone. With forking, that would leave a process waiting at the wrong
  // point.
  assert(!m_action_live);
}

//----------------------------------------------------------------------------------------------------------------------

// Resets the rule list, trying to find the first valid allocation.

void Rule_List::Reset_String()
{
  m_needs_reset = false;
  m_is_valid = true;

  if (size() == 0 && m_allowed_length != 0)
  {
#ifdef SHORT_RULE_TRACE
    cerr << "RESET: " << Utility::indent << "Rules: " << *this << endl;
    Utility::Indent();

    cerr << "RESET: " << Utility::indent << "Rules: " << *this << " -> ALLOCATIONS NOT VALID" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    Invalidate();
    return;
  }

  // When sampling, the only allocation is the chosen one, and each rule gets its own part of the derivation
  if (m_sample != nullptr)
  {
    for (size_type i = 0; i < size(); i++)
      (*this)[i]->Set_Sample(m_sample->children[i]);

    Set_Allocations(m_sample->allocation);

    if (!Allocation_Is_Valid())
      Invalidate();

    return;
  }

  // First initialize to first allocation
  {
#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
    m_cache_entry = &Allocations_Cache::Get_Entry(*this);
    m_current_allocations = m_cache_entry->allocations.begin();
    m_replaying_allocations = m_replay_allocations && m_cache_entry->finalized;

    if (m_current_allocations == m_cache_entry->allocations.end() && m_cache_entry->finalized)
    {
      Invalidate();
      return;
    }

    if (m_current_allocations != m_cache_entry->allocations.end())
      Set_Allocations(*m_current_allocations);
    else
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION
    {
      vector<unsigned int> initial_allocations(size(), 0);

      if (size() > 0)
        initial_allocations[0] = m_allowed_length;

      Set_Allocations(initial_allocations);
    }
  }

  // Now check that there is a valid allocation
  if (Allocation_Is_Valid())
  {
#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
    if (!m_replaying_allocations)
      Allocations_Cache::Store_Allocations(*m_cache_entry, *this);
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

    return;
  }

  if (!Find_Next_Valid_Allocation())
    Invalidate();
}

//----------------------------------------------------------------------------------------------------------------------

void Rule_List::Invalidate()
{
  m_is_valid = false;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Is_Valid()
{
  if (m_needs_reset)
    Reset_String();

  return m_is_valid;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Check_For_String()
{
  if (m_needs_reset)
    Reset_String();

#ifdef SHORT_RULE_TRACE
  cerr << "CHECK: " << Utility::indent << *this << "(" << m_allowed_length << ")";

  list<const Rule*> previous_rules;

  for (const Rule* a_rule = m_previous_rule; a_rule != nullptr; a_rule = a_rule->Get_Previous_Rule())
    previous_rules.push_front(a_rule);

  cerr << " (Prefix rules: " << previous_rules << ")" << endl;
  Utility::Indent();
#endif // SHORT_RULE_TRACE

  if (!Is_Valid())
  {
#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " -> NOT VALID" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    return false;
  }

  if (m_action_live)
  {
#ifdef ACTION_TRACE
    cerr << "ACT'N: " << Utility::indent << "Calling " << Utility::readable_type_name(typeid(*this))
         << "::Undo_Action\n";
#endif // ACTION_TRACE
    if (Needs_Fork())
      Undo_Action_With_Fork();
    else
      Undo_Action();
    m_action_live = false;
  }

  bool string_exists = false;

  if (size() == 0)
  {
    // An empty production has one string, if its action allows it
    if (m_first_string)
    {
      m_first_string = false;
      string_exists = Check_Action();
    }
  }
  else
  {
    if ((m_first_string && Check_For_String_Without_Incrementing(begin()))
        || (!m_first_string && Check_For_String_In_Current_Allocation())
        || Check_For_String_In_Incremented_Allocation())
    {
      m_first_string = false;
      string_exists = true;
    }
  }

  if (string_exists)
  {
#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " -> VALID" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    return true;
  }
  else
  {
#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " -> NOT VALID" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    return false;
  }
}

//----------------------------------------------------------------------------------------------------------------------

// Checks to see if there is a string, without incrementing the string. (Note that this is different from
// Check_For_String_In_Current_Allocation in that Check_For_String_In_Current_Allocation increments the string.)

const bool Rule_List::Check_For_String_Without_Incrementing(const iterator in_start_rule)
{
#ifdef SHORT_RULE_TRACE
  cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " Check without incrementing" << endl;
  Utility::Indent();
#endif // SHORT_RULE_TRACE

  iterator a_rule = in_start_rule;

  while (1)
  {
    // A terminal's string changes when asked for the next one. (Nonterminals mark where their own text changes.)
    if ((*a_rule)->m_is_terminal)
      (*a_rule)->Mark_Changed();

    if (Check_Rule(*a_rule))
    {
      m_depth_after.resize(size());
      m_depth_after[a_rule - begin()] = Checkpoint::Depth();

      a_rule++;

      if (a_rule != end())
      {
        // TODO: Can we avoid extra calls to Reset_String by resetting before entering the loop?
        (*a_rule)->Reset_String();

        continue;
      }

      if (Check_Action())
      {
#ifdef SHORT_RULE_TRACE
        cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " -> Valid string exists" << endl;

        Utility::Unindent();
#endif // SHORT_RULE_TRACE

        return true;
      }

      /*
      {
      cerr << "Failed semantic check:";

      if (failed)
      cerr << " (again)";
      cerr << "\n<";

      Rule_List::const_iterator a_rule;

      for (a_rule = begin(); a_rule != end(); a_rule++)
      {
      if (a_rule != begin())
      cerr << ',';
      cerr << Utility::readable_type_name(typeid(**a_rule)) << "(" <<
      (*a_rule)->Get_Accessed() << ")";
      }

      cerr << ">\n";
      failed = true;
      }

      */
    }

    if (a_rule == begin())
    {
#ifdef SHORT_RULE_TRACE
      cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " -> No valid string in rules" << endl;
      Utility::Unindent();
#endif // SHORT_RULE_TRACE

      return false;
    }

    // Every rule found a string, so this rule list's action failed
    bool action_failed = (a_rule == end());

    a_rule--;

#ifndef DISABLE_SKIP_TO_TOUCHED_VARIABLE_OPTIMIZATION
    // Only a failed action can be fixed by skipping to the last rule whose value it looked at. When a rule simply ran
    // out of strings, the rule before it is next, whatever the action looked at last time.
    if (!action_failed)
      continue;

    iterator original_rule = a_rule;

    // After an action was undone by ending a child process, carry on with the next string as usual, without skipping
    if (m_skip_disabled)
    {
      m_skip_disabled = false;
      continue;
    }

    while (a_rule != begin() && !(*a_rule)->Get_Accessed())
      a_rule--;

    // In case the action failed due to checking some external state, rather than touching the rules in our rule list
    if (!(*a_rule)->Get_Accessed())
    {
      a_rule = original_rule;
    }
    // A forked action can't be undone out of order, so don't skip over rules that have one in effect.
    else if (a_rule != original_rule && m_depth_after[a_rule - begin()] != Checkpoint::Depth())
    {
      a_rule = original_rule;
    }
    else
    {
      (*a_rule)->Set_Accessed(false);

      // The rules skipped over will be reset without asking them for another string, so undo their actions now, latest
      // first. They must also give up their equivalence terminal values: otherwise the rule skipped to could take a
      // value that no earlier terminal holds, as in "id_2 id_2 id_1 id_1".
      for (iterator skipped = original_rule; skipped != a_rule; skipped--)
      {
        (*skipped)->Undo_Live_Actions();
        (*skipped)->Release_Claims();
      }
    }
#endif // DISABLE_SKIP_TO_TOUCHED_VARIABLE_OPTIMIZATION
  }

  assert(false);
  return false;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Check_Rule(Rule* in_rule)
{
  if (in_rule->m_is_terminal && in_rule->Get_Sample() != nullptr)
    return in_rule->Check_For_Sampled_Terminal_String();

  return in_rule->Check_For_String();
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Check_Action()
{
  // Record which rules this action looks at, for the skip-to-touched-variable optimization
  for (iterator a_rule = begin(); a_rule != end(); a_rule++)
    (*a_rule)->Set_Accessed(false);

  if (Needs_Fork())
    return Check_Action_With_Fork();

  // All rules appear to have a string. Now see if the action executes successfully.
  m_error_occurred = false;
  CURRENTLY_ACTIVE_RULE_LIST = this;

#ifdef ACTION_TRACE
  cerr << "ACT'N: " << Utility::indent << "Calling " << Utility::readable_type_name(typeid(*this)) << "::Do_Action\n";
#endif // ACTION_TRACE
  Do_Action();

  if (!m_error_occurred)
  {
    m_action_live = true;
    return true;
  }

#ifdef ACTION_TRACE
  cerr << "ACT'N: " << Utility::indent << "Calling " << Utility::readable_type_name(typeid(*this)) << "::Undo_Action\n";
#endif // ACTION_TRACE
  Undo_Action();

  return false;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Check_For_String_In_Current_Allocation()
{
#ifdef SHORT_RULE_TRACE
  cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " Check in current allocations" << endl;
  Utility::Indent();
#endif // SHORT_RULE_TRACE

  // Starting from the last rule, increment the rules like an odometer. Check_For_String_Without_Incrementing backtracks
  // as far as the first rule, so when it fails, every combination has been tried. (Trying again from an earlier rule
  // would ask rules that the skip-to-touched-variable optimization skipped over for more strings, although the rules
  // before them are exhausted and their actions undone.)
  iterator end_rule = end();
  end_rule--;

  if (Check_For_String_Without_Incrementing(end_rule))
  {
#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " -> Valid string exists in current allocations"
         << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    return true;
  }

#ifdef SHORT_RULE_TRACE
  cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " -> No valid string in current allocations" << endl;
  Utility::Unindent();
#endif // SHORT_RULE_TRACE

  return false;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Check_For_String_In_Incremented_Allocation()
{
#ifdef SHORT_RULE_TRACE
  cerr << "CHECK: " << Utility::indent << "Rules: " << *this << " Check in incremented allocations" << endl;
  Utility::Indent();
#endif // SHORT_RULE_TRACE

  while (Find_Next_Valid_Allocation())
  {
    if (Check_For_String_Without_Incrementing(begin()))
    {
#ifdef SHORT_RULE_TRACE
      cerr << "RESET: " << Utility::indent << "Rules: " << *this << " -> String exists in incremented allocations"
           << endl;
      Utility::Unindent();
#endif // SHORT_RULE_TRACE

      return true;
    }
  }

#ifdef SHORT_RULE_TRACE
  cerr << "RESET: " << Utility::indent << "Rules: " << *this << " -> No string exists in incremented allocations"
       << endl;
  Utility::Unindent();
#endif // SHORT_RULE_TRACE

  return false;
}

//----------------------------------------------------------------------------------------------------------------------

// The left-most invalid rule must be incremented.

const bool Rule_List::Find_Next_Valid_Allocation()
{
  if (m_sample != nullptr)
    return false;

#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
  // The finished cache entry holds every valid allocation, in the order the search below finds them. Stepping through
  // it skips the search, which tries every way of splitting the length among the rules and took most of the time of
  // grammars with long productions of terminals.
  if (m_replaying_allocations)
  {
    if (m_current_allocations == m_cache_entry->allocations.end())
      return false;

    m_current_allocations++;

    if (m_current_allocations == m_cache_entry->allocations.end())
      return false;

    Move_To_Allocation(*m_current_allocations);

    return true;
  }
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

  while (1)
  {
    iterator first_invalid_rule;

    for (first_invalid_rule = begin(); first_invalid_rule != end(); first_invalid_rule++)
    {
      if (!(*first_invalid_rule)->Needs_Reset())
        (*first_invalid_rule)->Reset_String();

      if (!(*first_invalid_rule)->Is_Valid())
        break;
    }

    if (first_invalid_rule == end())
      first_invalid_rule--;

    unsigned int old_allocation = (*first_invalid_rule)->Get_Allowed_Length();

    while ((*first_invalid_rule)->Get_Allowed_Length() == old_allocation)
    {
      if (!Increment_Allocation())
      {
#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
        Allocations_Cache::Finalize(*m_cache_entry, *this);
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

        return false;
      }
    }

    if (Allocation_Is_Valid())
    {
#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
      Allocations_Cache::Store_Allocations(*m_cache_entry, *this);
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

      return true;
    }
  }
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Allocation_Is_Valid()
{
#ifdef SHORT_RULE_TRACE
  cerr << "RESET: " << Utility::indent << "Rules: " << *this << " TRYING ALLOCATIONS" << endl;
  Utility::Indent();
#endif // SHORT_RULE_TRACE

  for (iterator a_rule = begin(); a_rule != end(); a_rule++)
  {
    if (!(*a_rule)->Is_Valid())
    {
#ifdef SHORT_RULE_TRACE
      cerr << "RESET: " << Utility::indent << "Rules: " << *this << " -> ALLOCATIONS NOT VALID" << endl;
      Utility::Unindent();
#endif // SHORT_RULE_TRACE

      return false;
    }
  }

#ifdef SHORT_RULE_TRACE
  cerr << "RESET: " << Utility::indent << "Rules: " << *this << " -> ALLOCATIONS VALID" << endl;
  Utility::Unindent();
#endif // SHORT_RULE_TRACE

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

void Rule_List::Do_Action()
{
}

//----------------------------------------------------------------------------------------------------------------------

void Rule_List::Undo_Action()
{
}

//----------------------------------------------------------------------------------------------------------------------

void Rule_List::Undo_Live_Actions()
{
  if (m_action_live)
  {
    // A forked action can only be undone in order, by ending its process. The skip-to-touched-variable optimization
    // doesn't skip over rules with forked actions in effect, so this can't happen.
    assert(!Needs_Fork());

#ifdef ACTION_TRACE
    cerr << "ACT'N: " << Utility::indent << "Calling " << Utility::readable_type_name(typeid(*this))
         << "::Undo_Action for a skipped rule\n";
#endif // ACTION_TRACE
    Undo_Action();
    m_action_live = false;
  }

  for (reverse_iterator a_rule = rbegin(); a_rule != rend(); a_rule++)
    (*a_rule)->Undo_Live_Actions();
}

//----------------------------------------------------------------------------------------------------------------------

void Rule_List::Release_Claims()
{
  for (iterator a_rule = begin(); a_rule != end(); a_rule++)
    (*a_rule)->Release_Claims();
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Needs_Fork() const
{
  return false;
}

//----------------------------------------------------------------------------------------------------------------------

const unsigned int Rule_List::Production_Index() const
{
  return 0;
}

//----------------------------------------------------------------------------------------------------------------------

const char* Rule_List::Production_Description() const
{
  return "";
}

//----------------------------------------------------------------------------------------------------------------------

// Runs the action in a child process. The child returns true and carries on generating with the action in effect. The
// parent returns false once the child has ended, with its memory as it was before the action ran: either the action
// failed, or it was in effect and has now been undone. Either way the parent carries on searching for the next string.

const bool Rule_List::Check_Action_With_Fork()
{
  Checkpoint::Outcome outcome;

  if (Checkpoint::Fork(Production_Index(), Production_Description(), outcome))
  {
    m_error_occurred = false;
    CURRENTLY_ACTIVE_RULE_LIST = this;

#ifdef ACTION_TRACE
    cerr << "ACT'N: " << Utility::indent << "Calling " << Utility::readable_type_name(typeid(*this))
         << "::Do_Action (forked)\n";
#endif // ACTION_TRACE
    Do_Action();

    if (!m_error_occurred)
    {
      m_action_live = true;
      return true;
    }

    // Tell the parent which rules the action looked at
    bool accessed[256];
    unsigned int count = size() <= 256 ? size() : 0;
    for (unsigned int i = 0; i < count; i++)
      accessed[i] = (*this)[i]->Get_Accessed();

    Checkpoint::Exit_Child(Checkpoint::ACTION_FAILED, accessed, count);
  }

  if (outcome == Checkpoint::ACTION_FAILED)
  {
    bool accessed[256];
    unsigned int count = Checkpoint::Get_Child_Accessed(accessed, 256);
    if (count == size())
      for (unsigned int i = 0; i < count; i++)
        (*this)[i]->Set_Accessed(accessed[i]);
  }
  else
  {
    m_skip_disabled = true;
  }

  return false;
}

//----------------------------------------------------------------------------------------------------------------------

void Rule_List::Undo_Action_With_Fork()
{
  if (!m_action_live)
    return;

#ifdef ACTION_TRACE
  cerr << "ACT'N: " << Utility::indent << "Undoing " << Utility::readable_type_name(typeid(*this))
       << " by ending its process\n";
#endif // ACTION_TRACE
  Checkpoint::Exit_Child(Checkpoint::ACTION_UNDONE);
}

//----------------------------------------------------------------------------------------------------------------------

const list<string>& Rule_List::Get_String()
{
  static list<string> strings;

  strings.clear();

  const_iterator a_rule;

  for (a_rule = begin(); a_rule != end(); a_rule++)
  {
    const list<string>& rule_strings = (*a_rule)->Get_String();
    strings.insert(strings.end(), rule_strings.begin(), rule_strings.end());
  }

  return strings;
}

//----------------------------------------------------------------------------------------------------------------------

void Rule_List::Append_Tokens(string& out_string)
{
  if (size() == 0)
    return;

  assert(Is_Valid());

  const_iterator a_rule;

  if (Rule::Rendering())
  {
    for (a_rule = begin(); a_rule != end(); a_rule++)
      (*a_rule)->Render(out_string);
  }
  else
  {
    for (a_rule = begin(); a_rule != end(); a_rule++)
      (*a_rule)->Append_Tokens(out_string);
  }
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule_List::Increment_Allocation()
{
  iterator end_rule = end();
  end_rule--;

  unsigned int last_allocation = (*end_rule)->Get_Allowed_Length();

  if (last_allocation == m_allowed_length)
  {
    return false;
  }

  (*end_rule)->Initialize(0, (*end_rule)->Get_Previous_Rule());

  iterator a_rule = end_rule;

  do
  {
    assert(a_rule != begin());
    a_rule--;
  } while ((*a_rule)->Get_Allowed_Length() == 0);

  (*a_rule)->Initialize((*a_rule)->Get_Allowed_Length() - 1, (*a_rule)->Get_Previous_Rule());

  a_rule++;

  (*a_rule)->Initialize(last_allocation + 1, (*a_rule)->Get_Previous_Rule());

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
const unsigned int Rule_List::Get_Allowed_Length() const
{
  return m_allowed_length;
}

//----------------------------------------------------------------------------------------------------------------------

const vector<unsigned int> Rule_List::Get_Allocations() const
{
  vector<unsigned int> allocations;

  const_iterator a_rule;

  for (a_rule = begin(); a_rule != end(); a_rule++)
    allocations.push_back((*a_rule)->Get_Allowed_Length());

  return allocations;
}
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

//----------------------------------------------------------------------------------------------------------------------

#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
// Leave the rules as the search above would on reaching the allocation: rules whose length changes start again at their
// new length, and the others are reset.

void Rule_List::Move_To_Allocation(const vector<unsigned int>& in_allocations)
{
  vector<unsigned int>::const_iterator an_allocation = in_allocations.begin();
  for (iterator a_rule = begin(); a_rule != end(); a_rule++, an_allocation++)
  {
    if ((*a_rule)->Get_Allowed_Length() != *an_allocation)
      (*a_rule)->Initialize(*an_allocation, (*a_rule)->Get_Previous_Rule());
    else if (!(*a_rule)->Needs_Reset())
      (*a_rule)->Reset_String();
  }
}
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

//----------------------------------------------------------------------------------------------------------------------

void Rule_List::Set_Allocations(const vector<unsigned int>& in_allocations)
{
  const_iterator a_rule;
  const Rule* previous_rule;
  vector<unsigned int>::const_iterator an_allocation;

  for (a_rule = begin(), previous_rule = m_previous_rule, an_allocation = in_allocations.begin(); a_rule != end();
       previous_rule = *a_rule, a_rule++, an_allocation++)
  {
    (*a_rule)->Initialize(*an_allocation, previous_rule);
  }
}

//----------------------------------------------------------------------------------------------------------------------

#ifdef SHORT_RULE_TRACE
ostream& operator<<(ostream& in_ostream, const Rule_List& in_rule_list)
{
  in_ostream << "<";

  Rule_List::const_iterator a_rule;

  for (a_rule = in_rule_list.begin(); a_rule != in_rule_list.end(); a_rule++)
  {
    if (a_rule != in_rule_list.begin())
      in_ostream << ',';
    in_ostream << Utility::readable_type_name(typeid(**a_rule)) << "(" << (*a_rule)->Get_Allowed_Length() << ")";
  }

  in_ostream << ">";

  return in_ostream;
}
#endif // SHORT_RULE_TRACE

//----------------------------------------------------------------------------------------------------------------------
