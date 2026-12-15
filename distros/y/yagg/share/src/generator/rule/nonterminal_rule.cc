#include "generator/rule/nonterminal_rule.h"
#include "generator/sampler/sampler.h"
#include <cxxabi.h>
#include <algorithm>
#include <cassert>

#ifdef SHORT_RULE_TRACE
#include <iostream>
#include "generator/utility/utility.h"

using namespace Utility;
#endif // SHORT_RULE_TRACE

using namespace std;

vector<pair<type_index, unsigned int>> Nonterminal_Rule::m_previous_reset_rules;

//----------------------------------------------------------------------------------------------------------------------

Nonterminal_Rule::Nonterminal_Rule()
{
  m_current_rule_list = m_rule_lists.end();
}

//----------------------------------------------------------------------------------------------------------------------

Nonterminal_Rule::~Nonterminal_Rule()
{
}

//----------------------------------------------------------------------------------------------------------------------

void Nonterminal_Rule::Reset_String()
{
#ifdef SHORT_RULE_TRACE
  cerr << "RESET: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this)) << "("
       << m_allowed_length << ")" << endl;
  Utility::Indent();
#endif // SHORT_RULE_TRACE

  // First avoid recursion. Resets nest, so the rules being reset form a stack, which is short and needs no allocation
  // once it has grown.
  const pair<type_index, unsigned int> rule_info(type_index(typeid(*this)), m_allowed_length);

  if (find(m_previous_reset_rules.begin(), m_previous_reset_rules.end(), rule_info) != m_previous_reset_rules.end())
  {
#ifdef SHORT_RULE_TRACE
    cerr << "RESET: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this))
         << " -> NOT VALID (RECURSION)" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    Invalidate();
    return;
  }

  m_previous_reset_rules.push_back(rule_info);

  Rule::Reset_String();

  if (m_rule_lists.empty())
  {
#ifdef SHORT_RULE_TRACE
    cerr << "RESET: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this))
         << " -> NOT VALID (EMPTY)" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    Invalidate();

    // Clear the recursion prevention data
    m_previous_reset_rules.pop_back();

    return;
  }

  m_current_rule_list = m_rule_lists.begin();

  while (m_current_rule_list != m_rule_lists.end())
  {
    // When sampling, only the chosen production is tried
    if (m_sample != nullptr)
    {
      if ((*m_current_rule_list)->Production_Number() != m_sample->production)
      {
        m_current_rule_list++;
        continue;
      }

      (*m_current_rule_list)->Set_Sample(m_sample);
    }

#ifdef SHORT_RULE_TRACE
    cerr << "RESET: " << Utility::indent << "Rule list " << (vector<Rule*>)(**m_current_rule_list) << "("
         << m_allowed_length << ")" << endl;
    Utility::Indent();
#endif // SHORT_RULE_TRACE

    (*m_current_rule_list)->Initialize(m_allowed_length, m_previous_rule);

    if ((*m_current_rule_list)->Is_Valid())
      break;

#ifdef SHORT_RULE_TRACE
    cerr << "RESET: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this))
         << " -> NOT VALID (RULE LIST INVALID)" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    m_current_rule_list++;
  }

  if (m_current_rule_list != m_rule_lists.end())
  {
#ifdef SHORT_RULE_TRACE
    cerr << "RESET: " << Utility::indent << "Rule list " << (vector<Rule*>)(**m_current_rule_list) << "("
         << m_allowed_length << ") -> VALID" << endl;
    Utility::Unindent();

    cerr << "RESET: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this)) << " -> VALID"
         << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE
  }
  else
  {
#ifdef SHORT_RULE_TRACE
    cerr << "RESET: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this))
         << " -> NOT VALID (ALL RULE LISTS INVALID)" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    Invalidate();
  }

  // Clear the recursion prevention data
  m_previous_reset_rules.pop_back();
}

//----------------------------------------------------------------------------------------------------------------------

const bool Nonterminal_Rule::Check_For_String()
{
#ifdef SHORT_RULE_TRACE
  cerr << "CHECK: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this)) << "("
       << m_allowed_length << ")";

  list<const Rule*> previous_rules;

  for (const Rule* a_rule = m_previous_rule; a_rule != nullptr; a_rule = a_rule->Get_Previous_Rule())
    previous_rules.push_front(a_rule);

  cerr << " (Prefix rules: " << previous_rules << ")" << endl;

  Utility::Indent();
#endif // SHORT_RULE_TRACE

  if (!Rule::Check_For_String() || m_current_rule_list == m_rule_lists.end())
  {
#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this))
         << " -> NOT VALID" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    return false;
  }

#ifdef SHORT_RULE_TRACE
  cerr << "CHECK: " << Utility::indent << "Rule list " << (vector<Rule*>)(**m_current_rule_list) << "("
       << m_allowed_length << ") TRYING" << endl;
  Utility::Indent();
#endif // SHORT_RULE_TRACE

  while (1)
  {
    if ((*m_current_rule_list)->Check_For_String())
      break;

#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Rule list: " << **m_current_rule_list << " -> NOT VALID" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    m_current_rule_list++;
    Mark_Changed();

    // When sampling, the chosen production was the only one
    if (m_sample != nullptr)
      m_current_rule_list = m_rule_lists.end();

    if (m_current_rule_list == m_rule_lists.end())
      break;

#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Rule list " << (vector<Rule*>)(**m_current_rule_list) << "("
         << m_allowed_length << ") TRYING" << endl;
    Utility::Indent();
#endif // SHORT_RULE_TRACE

    (*m_current_rule_list)->Initialize(m_allowed_length, m_previous_rule);
  }

  if (m_current_rule_list == m_rule_lists.end())
  {
#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this))
         << " -> NOT VALID" << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    return false;
  }
  else
  {
#ifdef SHORT_RULE_TRACE
    cerr << "CHECK: " << Utility::indent << "Rule list: " << **m_current_rule_list << " -> VALID" << endl;
    Utility::Unindent();

    cerr << "CHECK: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this)) << " -> VALID"
         << endl;
    Utility::Unindent();
#endif // SHORT_RULE_TRACE

    return true;
  }
}

//----------------------------------------------------------------------------------------------------------------------

void Nonterminal_Rule::Append_Tokens(string& out_string) const
{
  assert(m_current_rule_list != m_rule_lists.end());

  (*m_current_rule_list)->Append_Tokens(out_string);
}

//----------------------------------------------------------------------------------------------------------------------

const Rule* Nonterminal_Rule::operator[](const unsigned int in_index) const
{
  assert(in_index <= (*m_current_rule_list)->size() - 1);

  return ((**m_current_rule_list)[in_index]);
}

//----------------------------------------------------------------------------------------------------------------------

//----------------------------------------------------------------------------------------------------------------------

void Nonterminal_Rule::Undo_Live_Actions()
{
  list<Rule_List*>::iterator a_rule_list;

  for (a_rule_list = m_rule_lists.begin(); a_rule_list != m_rule_lists.end(); a_rule_list++)
    (*a_rule_list)->Undo_Live_Actions();
}

//----------------------------------------------------------------------------------------------------------------------

void Nonterminal_Rule::Release_Claims()
{
  list<Rule_List*>::iterator a_rule_list;

  for (a_rule_list = m_rule_lists.begin(); a_rule_list != m_rule_lists.end(); a_rule_list++)
    (*a_rule_list)->Release_Claims();
}
