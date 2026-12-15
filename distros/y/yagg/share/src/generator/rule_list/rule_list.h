#ifndef RULE_LIST_H
#define RULE_LIST_H

#include <list>
#include <string>
#include <vector>
#include <iostream>
#include <utility>
#include <set>

#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
#include "generator/allocations/allocations_cache.h"
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

using namespace std;

#include "generator/utility/utility.h"

class Rule;
struct Sample_Node;

class Rule_List : public vector<Rule *>
{
  friend class Nonterminal_Rule;

#ifdef SHORT_RULE_TRACE
  friend string Utility::to_string(const Rule_List &in_rule_list, const bool &in_show_lengths);
#endif // SHORT_RULE_TRACE

public:
  Rule_List();

  virtual ~Rule_List();

  virtual void Initialize(const unsigned int in_allowed_length, const Rule *in_previous_rule = nullptr);
  virtual void Reset_String();

  virtual void Invalidate();
  virtual const bool Is_Valid();

  virtual const bool Check_For_String();
  virtual void Append_Tokens(string &out_string);
  // The tokens of the current string, only valid until the next call. The generator itself doesn't use it.
  virtual const list<string> &Get_String();

#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
  virtual const unsigned int Get_Allowed_Length() const;
  virtual const vector<unsigned int> Get_Allocations() const;
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

  virtual void Set_Allocations(const vector<unsigned int> &in_allocations);

  // Force the rule list to the derivation chosen when sampling: its production must be this rule list's, and its rules
  // get its lengths and their own derivations. nullptr when not sampling.
  void Set_Sample(const Sample_Node *in_sample) { m_sample = in_sample; }
  // Which production of its nonterminal it is, counting from 0, as in the nonterminal's Forest_Symbol
  const unsigned int Production_Number() const { return m_production_number; }
  // Make it production in_number of a generated nonterminal. in_cache_key tells its allocations cache entries from
  // those of other productions, which have the same type.
  void Set_Production(const unsigned int in_number, const void *in_cache_key)
  {
    m_production_number = in_number;
    m_cache_key = in_cache_key;
  }
  // What the allocations cache keeps its entries under: the cache key, or else the rule list's type
  const void *Cache_Key() const;

  // Undo this rule list's action and those of its rules, latest first
  virtual void Undo_Live_Actions();

  // Give up the equivalence terminal values held by this rule list's rules
  virtual void Release_Claims();

  friend ostream &operator<<(ostream &in_ostream, const Rule_List &in_rule_list);
  friend void Utility::yyerror();

private:
  Rule_List(const Rule_List &in_rule_list);

protected:
  virtual const bool Check_For_String_Without_Incrementing(const iterator in_start_rule);
  virtual const bool Check_Action();
  virtual const bool Check_For_String_In_Current_Allocation();
  virtual const bool Check_For_String_In_Incremented_Allocation();

  virtual const bool Find_Next_Valid_Allocation();
  virtual const bool Increment_Allocation();
  virtual const bool Allocation_Is_Valid();

  virtual void Do_Action();
  virtual void Undo_Action();

  // Productions whose action has side effects but no unaction block fork before running the action, so that undoing it
  // is a matter of ending the child process. See generator/checkpoint/checkpoint.h.
  virtual const bool Needs_Fork() const;
  virtual const unsigned int Production_Index() const;
  virtual const char *Production_Description() const;

  const bool Check_Action_With_Fork();
  void Undo_Action_With_Fork();

  const Rule *m_previous_rule;
  unsigned int m_allowed_length;
  bool m_is_valid;
  bool m_needs_reset;
  bool m_first_string;
  bool m_error_occurred;
  // Whether this rule list's action has run and not been undone yet. For a forked action, that is only ever true in the
  // child process.
  bool m_action_live;

  // Set after the action was undone by ending a child process, so that the next backtrack doesn't skip rules
  bool m_skip_disabled;
  // How many actions were in effect after each rule found its string
  vector<unsigned int> m_depth_after;

  list<const Rule *> m_terminals;

  const Sample_Node *m_sample;
  unsigned int m_production_number;
  const void *m_cache_key;

  // Ask a rule for its next string, or for its sampled one
  static const bool Check_Rule(Rule *in_rule);

#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION
  // This rule list's cache entry, for its type and current length
  Allocations_Cache::Entry *m_cache_entry;
  list<vector<unsigned int>>::const_iterator m_current_allocations;
  // Whether the cache entry held every valid allocation at the last reset, so that the next ones are read from it
  // instead of searched for
  bool m_replaying_allocations;

  void Move_To_Allocation(const vector<unsigned int> &in_allocations);

  // False if the grammar has a nonterminal that can derive itself at the same length, so that which allocations are
  // valid depends on where the rule list is. Written by yagg in model/utility/grammar_properties.cc.
  static const bool m_replay_allocations;
#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION

  static Rule_List *CURRENTLY_ACTIVE_RULE_LIST;
};

#endif // RULE_LIST_H
