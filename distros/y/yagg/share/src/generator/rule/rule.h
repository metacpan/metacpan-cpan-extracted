#ifndef RULE_H
#define RULE_H

#include <string>
#include <list>
#include <vector>
#include <iostream>
#include <typeinfo>

using namespace std;

struct Sample_Node;
struct Forest_Symbol;

class Rule
{
  friend class Rule_List;

public:
  virtual ~Rule();

  virtual void Initialize(const unsigned int in_allowed_length, const Rule* in_previous_rule = nullptr);
  virtual const unsigned int Get_Allowed_Length() const;
  virtual void Reset_String();

  virtual void Invalidate();
  virtual const bool Is_Valid();
  virtual const bool Needs_Reset() const;

  virtual const bool Check_For_String();
  // The rule's current tokens. Builds the list from Append_Tokens, so it is only valid until the next call. The
  // generator itself doesn't use it.
  virtual const list<string>& Get_String() const;

  // Append this rule's current tokens to out_string, each followed by a NUL character. The generator builds the whole
  // string this way, and the caching nonterminals store their strings this way.
  virtual void Append_Tokens(string& out_string) const;
  static void Append_Token(const string& in_token, string& out_string);

  // Append this rule's current tokens to out_string like Append_Tokens, but reuse the part of the previous string that
  // hasn't changed. Rules record where their tokens went in out_string, and Mark_Changed lowers the mark below which
  // the previous string is still valid. out_string must hold the previous string, and is only truncated where the first
  // changed token starts. Call Begin_Output first and End_Output after the root rule.
  void Render(string& out_string) const;
  static void Begin_Output();
  static void End_Output(string& out_string);
  // Whether Render is running, so Rule_List renders its rules too
  static bool Rendering() { return s_output_rendering; }

  // Where the last Render started writing: the tokens before it are as they were in the previous string
  static string::size_type First_Changed() { return s_output_first_write; }

  // The length the generator was asked for, and the symbols of the start rules whose strings it prints. A nonterminal
  // of that length spans the whole string, so its strings are generated only once.
  static void Set_Request(const unsigned int in_length, const vector<const Forest_Symbol *> &in_roots)
  {
    s_requested_length = in_length;
    s_requested_roots = in_roots;
  }
  static unsigned int Requested_Length() { return s_requested_length; }
  static const vector<const Forest_Symbol *> &Requested_Roots() { return s_requested_roots; }

  virtual const Rule* Get_Previous_Rule() const;

  virtual const Rule* operator[](const unsigned int in_index) const = 0;

  // Undo the actions in effect in this rule's current string, latest first
  virtual void Undo_Live_Actions();

  // Give up the equivalence terminal values held in this rule's current string, for a rule that will be reset before it
  // is used again
  virtual void Release_Claims();

  // Note that this rule's text may change, so that the next Render doesn't reuse it from the previous output
  void Mark_Changed() const
  {
    if (m_output_start < s_output_unchanged)
      s_output_unchanged = m_output_start;
  }

  // Note that this rule's text may change after its first in_offset bytes
  void Mark_Changed_After(const string::size_type in_offset) const
  {
    if (m_output_start != string::npos && m_output_start + in_offset < s_output_unchanged)
      s_output_unchanged = m_output_start + in_offset;
  }

  virtual const bool Get_Accessed() const;
  virtual void Set_Accessed(const bool accessed);

  // Force the rule to one derivation when sampling (generate -n): its next Initialize and Reset_String offer only that
  // one. nullptr when not sampling.
  void Set_Sample(const Sample_Node* in_sample) { m_sample = in_sample; }
  const Sample_Node* Get_Sample() const { return m_sample; }

  // While sampling, ask a terminal for the string the sample chose: the first call steps it to that string, and later
  // ones find no more
  const bool Check_For_Sampled_Terminal_String();

protected:
  Rule();

private:
  Rule(const Rule& in_rule);

protected:
  const Rule* m_previous_rule;
  unsigned int m_allowed_length;
  bool m_is_valid;
  bool m_needs_reset;
  bool m_accessed;
  // Set by Terminal_Rule, so that Rule_List can mark a terminal changed before asking it for its next string, whatever
  // class implements it
  bool m_is_terminal;

  // The derivation chosen when sampling, or nullptr. See Set_Sample.
  const Sample_Node* m_sample;
  // Whether a sampled terminal has given its string since its reset
  bool m_sample_given;

  // Where this rule's tokens were in the output when last rendered
  mutable string::size_type m_output_start;
  mutable string::size_type m_output_end;

  // The previous output is valid before this offset
  static string::size_type s_output_unchanged;
  // While reusing the previous output: where the text rendered so far ends
  static string::size_type s_output_position;
  static bool s_output_reusing;
  static bool s_output_rendering;
  static string::size_type s_output_first_write;

  static unsigned int s_requested_length;
  static vector<const Forest_Symbol *> s_requested_roots;

  // While rendering, the number of bytes at the start of this rule's text that are as they were in the previous output,
  // up to in_bytes. Moves the output position past them. Rules whose text partly changes call it from Append_Tokens,
  // after Mark_Changed_After.
  string::size_type Reuse_Output(const string::size_type in_bytes) const
  {
    if (!s_output_reusing || m_output_start != s_output_position || m_output_start + in_bytes > s_output_unchanged)
      return 0;

    s_output_position += in_bytes;
    return in_bytes;
  }

  // Stop reusing the previous output: truncate it where the new text starts
  static void Begin_Write(string& out_string)
  {
    if (s_output_reusing)
    {
      s_output_first_write = s_output_position;
      out_string.resize(s_output_position);
      s_output_reusing = false;
    }
  }
};

ostream& operator<<(ostream& in_ostream, const vector<Rule*>& in_rule_list);
ostream& operator<<(ostream& in_ostream, const vector<const Rule*>& in_rule_list);
ostream& operator<<(ostream& in_ostream, const list<Rule*>& in_rule_list);
ostream& operator<<(ostream& in_ostream, const list<const Rule*>& in_rule_list);

#endif // RULE_H
