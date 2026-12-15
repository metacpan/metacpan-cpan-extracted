#include "generator/rule/generated_nonterminal_rule.h"
#include "generator/forest/forest.h"
#include "generator/sampler/sampler.h"

#ifdef SHORT_RULE_TRACE
#include <iostream>
#include "generator/utility/utility.h"
#endif // SHORT_RULE_TRACE

using namespace std;

//----------------------------------------------------------------------------------------------------------------------

Generated_Nonterminal_Rule::Generated_Nonterminal_Rule(const Production_Info *in_productions,
                                                       const unsigned int in_production_count,
                                                       const Symbol_Getter in_symbol)
    : m_production_info(in_productions), m_production_count(in_production_count), m_symbol(in_symbol),
      m_productions(in_production_count, nullptr)
{
}

//----------------------------------------------------------------------------------------------------------------------

Generated_Nonterminal_Rule::~Generated_Nonterminal_Rule()
{
  for (unsigned int i = 0; i < m_production_count; i++)
    delete m_productions[i];
}

//----------------------------------------------------------------------------------------------------------------------

void Generated_Nonterminal_Rule::Initialize(const unsigned int in_allowed_length, const Rule *in_previous_rule)
{
  m_rule_lists.clear();

  for (unsigned int i = 0; i < m_production_count; i++)
  {
#ifndef DISABLE_PRODUCTION_LENGTH_OPTIMIZATION
    const Production_Info &info = m_production_info[i];

    if (info.exact ? in_allowed_length != info.length : in_allowed_length < info.length)
      continue;
#endif // DISABLE_PRODUCTION_LENGTH_OPTIMIZATION

    if (m_productions[i] == nullptr)
      m_productions[i] = Make_Production(m_production_info[i], i);

    m_rule_lists.push_back(m_productions[i]);
  }

  Nonterminal_Rule::Initialize(in_allowed_length, in_previous_rule);
}

//----------------------------------------------------------------------------------------------------------------------

Rule_List *Generated_Nonterminal_Rule::Make_Production(const Production_Info &in_info, const unsigned int in_number)
{
  Rule_List *production = in_info.create();

  production->Set_Production(in_number, &in_info);

  production->reserve(in_info.rule_count);

  for (unsigned int i = 0; i < in_info.rule_count; i++)
    production->push_back(in_info.rules[i]->create());

  return production;
}

//----------------------------------------------------------------------------------------------------------------------

vector<const Forest_Symbol *> Generated_Nonterminal_Rule::Children_Symbols(const Production_Info &in_info)
{
  vector<const Forest_Symbol *> symbols;

  symbols.reserve(in_info.rule_count);

  for (unsigned int i = 0; i < in_info.rule_count; i++)
    symbols.push_back(&in_info.rules[i]->symbol());

  return symbols;
}

//----------------------------------------------------------------------------------------------------------------------

const Forest_Symbol &Generated_Nonterminal_Rule::Find_Symbol(Forest_Symbol *&io_symbol, bool &io_adding,
                                                             const type_info &in_type,
                                                             const Production_Info *in_productions,
                                                             const unsigned int in_production_count)
{
  if (io_symbol == nullptr)
    io_symbol = new Forest_Symbol(type_index(in_type));

  if (io_symbol->filled || io_adding)
    return *io_symbol;

  io_adding = true;

  for (unsigned int i = 0; i < in_production_count; i++)
  {
#ifndef DISABLE_PRODUCTION_LENGTH_OPTIMIZATION
    io_symbol->Add_Production(in_productions[i].exact, in_productions[i].length, Children_Symbols(in_productions[i]));
#else
    io_symbol->Add_Production(false, 0, Children_Symbols(in_productions[i]));
#endif // DISABLE_PRODUCTION_LENGTH_OPTIMIZATION
  }

  io_symbol->filled = true;

  return *io_symbol;
}

//----------------------------------------------------------------------------------------------------------------------

Caching_Nonterminal_Rule::Caching_Nonterminal_Rule(const Production_Info *in_productions,
                                                   const unsigned int in_production_count,
                                                   const Symbol_Getter in_symbol)
    : Generated_Nonterminal_Rule(in_productions, in_production_count, in_symbol)
{
  m_sample_first = true;
#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
  m_cursor = new Forest_Cursor;
  m_first_string = true;
  m_exhausted = false;
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
}

//----------------------------------------------------------------------------------------------------------------------

Caching_Nonterminal_Rule::~Caching_Nonterminal_Rule()
{
#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
  delete m_cursor;
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
}

//----------------------------------------------------------------------------------------------------------------------

void Caching_Nonterminal_Rule::Initialize(const unsigned int in_allowed_length, const Rule *in_previous_rule)
{
#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
  // The strings come from the forest, so the productions aren't needed
  Rule::Initialize(in_allowed_length, in_previous_rule);
#else
  Generated_Nonterminal_Rule::Initialize(in_allowed_length, in_previous_rule);
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
}

//----------------------------------------------------------------------------------------------------------------------

void Caching_Nonterminal_Rule::Reset_String()
{
  // When sampling, the string is the chosen derivation, written out from it
  if (m_sample != nullptr)
  {
    Rule::Reset_String();
    m_sample_first = true;
    return;
  }

#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
#ifdef SHORT_RULE_TRACE
  cerr << "RESET: " << Utility::indent << "Nonterminal: " << Utility::readable_type_name(typeid(*this)) << "("
       << m_allowed_length << ") [Using forest]" << endl;
#endif // SHORT_RULE_TRACE

  // Rule::Reset_String also makes it valid again: the same object may have been invalidated at another length
  Rule::Reset_String();

  m_first_string = true;
  m_exhausted = false;

  if (!Forest::Has_Strings(m_symbol(), m_allowed_length) || !m_cursor->Reset(&m_symbol(), m_allowed_length))
    Invalidate();
#else
  Nonterminal_Rule::Reset_String();
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
}

//----------------------------------------------------------------------------------------------------------------------

const bool Caching_Nonterminal_Rule::Check_For_String()
{
  if (m_sample != nullptr)
  {
    if (!Rule::Check_For_String())
      return false;

    Mark_Changed();

    if (!m_sample_first)
      return false;

    m_sample_first = false;
    return true;
  }

#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
  if (!Rule::Check_For_String() || m_exhausted)
    return false;

  if (m_first_string)
  {
    Mark_Changed();
    m_first_string = false;
    return true;
  }

  if (m_cursor->Next())
  {
    // Consecutive strings usually differ only near the end, so the next Render can reuse the start of this one
    Mark_Changed_After(m_cursor->Unchanged_Bytes());
    return true;
  }

  Mark_Changed();
  m_exhausted = true;
  return false;
#else
  return Nonterminal_Rule::Check_For_String();
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
}

//----------------------------------------------------------------------------------------------------------------------

void Caching_Nonterminal_Rule::Append_Tokens(string &out_string) const
{
  if (m_sample != nullptr)
  {
    Sampler::Append_Tokens(m_sample, out_string);
    return;
  }

#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
  // While rendering, keep the start that hasn't changed since last time
  if (m_cursor->Unchanged_Bytes() > 0 && Reuse_Output(m_cursor->Unchanged_Bytes()) > 0)
    m_cursor->Append_Changed_Tokens(out_string);
  else
    m_cursor->Append_Tokens(out_string);
#else
  Nonterminal_Rule::Append_Tokens(out_string);
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
}
