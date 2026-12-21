#include "generator/rule/rule.h"
#include "generator/utility/utility.h"
#include "generator/sampler/sampler.h"

//----------------------------------------------------------------------------------------------------------------------

string::size_type Rule::s_output_unchanged = 0;
string::size_type Rule::s_output_position = 0;
bool Rule::s_output_reusing = false;
bool Rule::s_output_rendering = false;
string::size_type Rule::s_output_first_write = 0;
unsigned int Rule::s_requested_length = 0;
vector<const Forest_Symbol *> Rule::s_requested_roots;

//----------------------------------------------------------------------------------------------------------------------

Rule::Rule()
{
  // Never rendered: there is nothing to reuse, and its changes don't matter until it's rendered, which its parent's
  // change makes happen
  m_output_start = string::npos;
  m_output_end = string::npos;

  m_is_valid = true;
  m_needs_reset = true;
  m_accessed = false;
  m_is_terminal = false;
  m_sample = nullptr;
  m_sample_given = false;
}

//----------------------------------------------------------------------------------------------------------------------

Rule::~Rule()
{
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Initialize(const unsigned int in_allowed_length, const Rule* in_previous_rule)
{
  m_allowed_length = in_allowed_length;
  m_previous_rule = in_previous_rule;
  m_needs_reset = true;
  m_accessed = false;
  m_sample_given = false;

  Mark_Changed();
}

//----------------------------------------------------------------------------------------------------------------------

const list<string>& Rule::Get_String() const
{
  static string tokens;
  static list<string> token_list;

  tokens.clear();
  Append_Tokens(tokens);

  token_list.clear();

  string::size_type start = 0;
  string::size_type end;

  while ((end = tokens.find('\0', start)) != string::npos)
  {
    token_list.push_back(tokens.substr(start, end - start));
    start = end + 1;
  }

  return token_list;
}

//----------------------------------------------------------------------------------------------------------------------

// Only rules written by hand that override Get_String get here: the generated ones append their tokens themselves
void Rule::Append_Tokens(string& out_string) const
{
  const list<string>& tokens = Get_String();

  list<string>::const_iterator a_token;

  for (a_token = tokens.begin(); a_token != tokens.end(); a_token++)
    Append_Token(*a_token, out_string);
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Append_Token(const string& in_token, string& out_string)
{
  Begin_Write(out_string);

  out_string += in_token;
  out_string += '\0';
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Render(string& out_string) const
{
  // Unchanged since it was rendered where the output has got to, so its tokens are still there. A rule that rendered no
  // tokens and was then marked changed has m_output_start == s_output_unchanged, and must be rendered again: it may
  // have tokens now.
  if (s_output_reusing && m_output_start == s_output_position && m_output_start < s_output_unchanged
      && m_output_end <= s_output_unchanged)
  {
    s_output_position = m_output_end;
    return;
  }

  // Otherwise render it. Its rules may still reuse their tokens, until the first one that writes.
  m_output_start = s_output_reusing ? s_output_position : out_string.size();

  Append_Tokens(out_string);

  m_output_end = s_output_reusing ? s_output_position : out_string.size();
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Begin_Output()
{
  s_output_rendering = true;
  s_output_reusing = true;
  s_output_position = 0;
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::End_Output(string& out_string)
{
  // Drop the rest of the previous string, if nothing wrote
  if (s_output_reusing)
  {
    Begin_Write(out_string);
    s_output_first_write = out_string.size();
  }

  s_output_rendering = false;
  s_output_unchanged = string::npos;
}

//----------------------------------------------------------------------------------------------------------------------

const unsigned int Rule::Get_Allowed_Length() const
{
  return m_allowed_length;
}

//----------------------------------------------------------------------------------------------------------------------

const Rule* Rule::Get_Previous_Rule() const
{
  return m_previous_rule;
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Reset_String()
{
  Mark_Changed();

  m_is_valid = true;
  m_needs_reset = false;
  m_accessed = false;
  m_sample_given = false;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule::Check_For_Sampled_Terminal_String()
{
  if (Needs_Reset())
    this->Reset_String();

  // Done: give up an equivalence terminal's value, as it does when it runs out of values, so that the next sample
  // starts with none in use
  if (m_sample_given)
  {
    Release_Claims();
    return false;
  }

  // A terminal's strings come in the order that the sampler numbered them. An equivalence terminal's depend on the
  // values that the ones before it use, as the sampler counted them.
  for (unsigned int i = 0; i <= m_sample->token; i++)
    if (!Check_For_String())
      return false;

  m_sample_given = true;

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule::Check_For_String()
{
  if (Needs_Reset())
    this->Reset_String();

  if (!Is_Valid())
    return false;

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Invalidate()
{
  m_is_valid = false;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule::Is_Valid()
{
  if (Needs_Reset())
    Reset_String();

  return m_is_valid;
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule::Needs_Reset() const
{
  return m_needs_reset;
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Undo_Live_Actions()
{
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Release_Claims()
{
}

//----------------------------------------------------------------------------------------------------------------------

const bool Rule::Get_Accessed() const
{
  return m_accessed;
}

//----------------------------------------------------------------------------------------------------------------------

void Rule::Set_Accessed(const bool accessed)
{
  m_accessed = accessed;
}

//----------------------------------------------------------------------------------------------------------------------

ostream& operator<<(ostream& in_ostream, const vector<Rule*>& in_rule_list)
{
  {
    in_ostream << "<";

    vector<Rule*>::const_iterator a_rule;

    for (a_rule = in_rule_list.begin(); a_rule != in_rule_list.end(); a_rule++)
    {
      if (a_rule != in_rule_list.begin())
        in_ostream << ',';
      // Work around "expression with side effects will be evaluated despite being used as an operand to 'typeid'
      // [-Wpotentially-evaluated-expression]"
      Rule& dereferenced_rule = **a_rule;
      in_ostream << Utility::readable_type_name(typeid(dereferenced_rule));
    }

    in_ostream << ">";
  }

  return in_ostream;
}

//----------------------------------------------------------------------------------------------------------------------

ostream& operator<<(ostream& in_ostream, const vector<const Rule*>& in_rule_list)
{
  {
    in_ostream << "<";

    vector<const Rule*>::const_iterator a_rule;

    for (a_rule = in_rule_list.begin(); a_rule != in_rule_list.end(); a_rule++)
    {
      if (a_rule != in_rule_list.begin())
        in_ostream << ',';
      // Work around "expression with side effects will be evaluated despite being used as an operand to 'typeid'
      // [-Wpotentially-evaluated-expression]"
      const Rule& dereferenced_rule = **a_rule;
      in_ostream << Utility::readable_type_name(typeid(dereferenced_rule));
    }

    in_ostream << ">";
  }

  return in_ostream;
}

//----------------------------------------------------------------------------------------------------------------------

ostream& operator<<(ostream& in_ostream, const list<Rule*>& in_rule_list)
{
  {
    in_ostream << "<";

    list<Rule*>::const_iterator a_rule;

    for (a_rule = in_rule_list.begin(); a_rule != in_rule_list.end(); a_rule++)
    {
      if (a_rule != in_rule_list.begin())
        in_ostream << ',';
      // Work around "expression with side effects will be evaluated despite being used as an operand to 'typeid'
      // [-Wpotentially-evaluated-expression]"
      Rule& dereferenced_rule = **a_rule;
      in_ostream << Utility::readable_type_name(typeid(dereferenced_rule));
    }

    in_ostream << ">";
  }

  return in_ostream;
}

//----------------------------------------------------------------------------------------------------------------------

ostream& operator<<(ostream& in_ostream, const list<const Rule*>& in_rule_list)
{
  {
    in_ostream << "<";

    list<const Rule*>::const_iterator a_rule;

    for (a_rule = in_rule_list.begin(); a_rule != in_rule_list.end(); a_rule++)
    {
      if (a_rule != in_rule_list.begin())
        in_ostream << ',';
      // Work around "expression with side effects will be evaluated despite being used as an operand to 'typeid'
      // [-Wpotentially-evaluated-expression]"
      const Rule& dereferenced_rule = **a_rule;
      in_ostream << Utility::readable_type_name(typeid(dereferenced_rule));
    }

    in_ostream << ">";
  }

  return in_ostream;
}
