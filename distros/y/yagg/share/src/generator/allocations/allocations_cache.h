#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION

#ifndef ALLOCATIONS_CACHE_H
#define ALLOCATIONS_CACHE_H

#include <map>
#include <list>
#include <vector>

using namespace std;

#include "generator/shared/searchable_list"

class Rule_List;

// The valid allocations found so far for each production (see Rule_List::Cache_Key) and length. A rule list looks up
// its entry once per reset and keeps a pointer to it, since the lookup was a large part of the search's time.
class Allocations_Cache
{
public:
  struct Entry
  {
    Entry() : finalized(false) {}

    searchable_list<vector<unsigned int>> allocations;
    // Whether all of the valid allocations are in the list
    bool finalized;
  };

  static Entry &Get_Entry(const Rule_List &in_rule_list);

  // Store the rule list's current allocation, unless it is already stored
  static void Store_Allocations(Entry &io_entry, const Rule_List &in_rule_list);
  static void Finalize(Entry &io_entry, const Rule_List &in_rule_list);

protected:
  static map<const void *, map<unsigned int, Entry>> m_entries;
};

#endif // ALLOCATIONS_CACHE_H

#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION
