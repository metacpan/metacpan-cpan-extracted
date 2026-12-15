#include <cstdlib>
#include <typeinfo>

#ifndef DISABLE_ALLOCATION_CACHING_OPTIMIZATION

#include "generator/allocations/allocations_cache.h"
#include "generator/rule_list/rule_list.h"
#include "generator/rule/rule.h"

#ifdef CACHING_TRACE
#include "generator/utility/utility.h"
#endif // CACHING_TRACE

map<const void *, map<unsigned int, Allocations_Cache::Entry>> Allocations_Cache::m_entries;

//----------------------------------------------------------------------------------------------------------------------

Allocations_Cache::Entry &Allocations_Cache::Get_Entry(const Rule_List &in_rule_list)
{
  return m_entries[in_rule_list.Cache_Key()][in_rule_list.Get_Allowed_Length()];
}

//----------------------------------------------------------------------------------------------------------------------

void Allocations_Cache::Store_Allocations(Entry &io_entry, const Rule_List &in_rule_list)
{
  // Compare in place, rather than copying the allocation first
  list<vector<unsigned int>>::const_iterator an_allocation;

  for (an_allocation = io_entry.allocations.begin(); an_allocation != io_entry.allocations.end(); an_allocation++)
  {
    if (an_allocation->size() != in_rule_list.size())
      continue;

    unsigned int i = 0;
    while (i < in_rule_list.size() && (*an_allocation)[i] == in_rule_list[i]->Get_Allowed_Length())
      i++;

    if (i == in_rule_list.size())
    {
#ifdef CACHING_TRACE
      vector<unsigned int> allocations = in_rule_list.Get_Allocations();
      cerr << "CACHE: " << Utility::indent << "Storing failed "
           << Utility::to_string(allocations.begin(), allocations.end()) << " for "
           << Utility::readable_type_name(typeid(in_rule_list)) << ", length " << in_rule_list.Get_Allowed_Length()
           << " (already in cache)" << endl;
#endif // CACHING_TRACE

      return;
    }
  }

  io_entry.allocations.push_back(in_rule_list.Get_Allocations());

#ifdef CACHING_TRACE
  const vector<unsigned int> &allocations = io_entry.allocations.back();
  cerr << "CACHE: " << Utility::indent << "Storing " << Utility::to_string(allocations.begin(), allocations.end())
       << " for " << Utility::readable_type_name(typeid(in_rule_list)) << ", length "
       << in_rule_list.Get_Allowed_Length() << endl;
#endif // CACHING_TRACE
}

//----------------------------------------------------------------------------------------------------------------------

void Allocations_Cache::Finalize(Entry &io_entry, const Rule_List &in_rule_list)
{
#ifdef CACHING_TRACE
  cerr << "CACHE: " << Utility::indent << "Finalizing cache for " << Utility::readable_type_name(typeid(in_rule_list))
       << ", length " << in_rule_list.Get_Allowed_Length() << endl;
#endif // CACHING_TRACE

  io_entry.finalized = true;
}

#endif // DISABLE_ALLOCATION_CACHING_OPTIMIZATION
