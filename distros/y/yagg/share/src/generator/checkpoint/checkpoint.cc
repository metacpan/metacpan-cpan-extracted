#include "generator/checkpoint/checkpoint.h"

#include <algorithm>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <vector>

#include <sys/mman.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

using namespace std;

// The deepest the process chain may get. Each action in effect for the current string adds one process, so a real
// grammar stays far below this. It guards against a runaway chain if something goes wrong.
#ifndef MAX_CHECKPOINT_DEPTH
#define MAX_CHECKPOINT_DEPTH 1000
#endif // MAX_CHECKPOINT_DEPTH

// When forking took at least this share of the run time, and at least this many seconds, the original process reports
// the fork cost when it exits. Setting YAGG_FORK_REPORT to 1 in the environment always reports it, and setting it to 0
// never does.
#ifndef CHECKPOINT_REPORT_THRESHOLD
#define CHECKPOINT_REPORT_THRESHOLD 0.10
#endif // CHECKPOINT_REPORT_THRESHOLD

#ifndef CHECKPOINT_REPORT_MINIMUM_SECONDS
#define CHECKPOINT_REPORT_MINIMUM_SECONDS 1.0
#endif // CHECKPOINT_REPORT_MINIMUM_SECONDS

namespace
{

// Exit statuses a child uses to tell its parent why it ended
const int EXIT_ACTION_FAILED = 100;
const int EXIT_ACTION_UNDONE = 101;
// Something went wrong further down the chain and has already been reported
const int EXIT_ERROR_REPORTED = 102;
// Generation stopped early on purpose; the whole chain should end
const int EXIT_FINISHED_EARLY = 103;

const unsigned int MAX_PRODUCTIONS = 4096;
const unsigned int MAX_ACCESSED = 256;
const unsigned int DESCRIPTION_LENGTH = 160;
const unsigned int REPORTED_PRODUCTIONS = 5;

struct Production_Stats
{
  unsigned long forks;
  unsigned long failed;
  double overhead;
  char description[DESCRIPTION_LENGTH];
};

// Kept in memory that every process in the chain shares
struct Shared_Data
{
  unsigned long strings;
  unsigned long forks;
  double overhead;
  unsigned int max_depth;

  // Written by a child just before it exits
  double exit_time;
  unsigned int accessed_count;
  bool accessed[MAX_ACCESSED];

  Production_Stats productions[MAX_PRODUCTIONS];
};

Shared_Data *shared = nullptr;
// Strings counted before the shared memory was set up
unsigned long strings_before_forking = 0;
pid_t original_pid = 0;
unsigned int depth = 0;
bool suppress_report = false;
volatile sig_atomic_t interrupted = 0;

double Now()
{
  struct timeval tv;
  gettimeofday(&tv, nullptr);
  return tv.tv_sec + tv.tv_usec / 1e6;
}

// The run starts when the program is loaded, not at the first fork
const double start_time = Now();

void Handle_Interrupt(int)
{
  interrupted = 1;
}

//----------------------------------------------------------------------------------------------------------------------

bool Larger_Overhead(const Production_Stats *a, const Production_Stats *b)
{
  return a->overhead > b->overhead;
}

void Report()
{
  if (shared == nullptr || suppress_report)
    return;

  // Only the original process reaches the end of the program. Any other process here means that an action was left in
  // effect.
  if (getpid() != original_pid)
  {
    cerr << "yagg generator: internal error: generation ended with " << depth << " action(s) still in effect" << endl;
    _exit(EXIT_ERROR_REPORTED);
  }

  double total = Now() - start_time;
  if (total <= 0)
    return;

  double share = shared->overhead / total;

  const char *setting = getenv("YAGG_FORK_REPORT");

  if (setting != nullptr && strcmp(setting, "0") == 0)
    return;

  bool always = setting != nullptr && strcmp(setting, "1") == 0;

  if (!always && (share < CHECKPOINT_REPORT_THRESHOLD || shared->overhead < CHECKPOINT_REPORT_MINIMUM_SECONDS))
    return;

  char line[512];

  snprintf(line, sizeof(line),
           "yagg generator: forking for action blocks took about %.0f%% of the run "
           "time (%.2f s of %.2f s, %lu forks, at most %u at once).",
           share * 100, shared->overhead, total, shared->forks, shared->max_depth);
  cerr << line << endl;

  vector<const Production_Stats *> productions;

  for (unsigned int i = 0; i < MAX_PRODUCTIONS; i++)
    if (shared->productions[i].forks > 0)
      productions.push_back(&shared->productions[i]);

  sort(productions.begin(), productions.end(), Larger_Overhead);

  if (!productions.empty())
    cerr << "yagg generator: productions that forked most:" << endl;

  for (unsigned int i = 0; i < productions.size() && i < REPORTED_PRODUCTIONS; i++)
  {
    snprintf(line, sizeof(line), "  %s: %lu forks (%lu failed), about %.0f%% of the run time",
             productions[i]->description, productions[i]->forks, productions[i]->failed,
             productions[i]->overhead / total * 100);
    cerr << line << endl;
  }

  cerr << "yagg generator: to avoid forking, write YAGG_PURE; in an action "
          "that only changes $$, or end the action with a YAGG_UNDO { } block."
       << endl;
}

//----------------------------------------------------------------------------------------------------------------------

void Initialize()
{
  void *memory = mmap(nullptr, sizeof(Shared_Data), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANON, -1, 0);

  if (memory == MAP_FAILED)
  {
    perror("yagg generator: couldn't map memory for checkpointing");
    exit(1);
  }

  shared = static_cast<Shared_Data *>(memory);
  memset(shared, 0, sizeof(Shared_Data));
  shared->strings = strings_before_forking;

  original_pid = getpid();

  atexit(Report);

  // Without SA_RESTART, so that waitpid in the original process returns when the user presses Ctrl-C, and the report
  // can still be printed.
  struct sigaction action;
  memset(&action, 0, sizeof(action));
  action.sa_handler = Handle_Interrupt;
  sigemptyset(&action.sa_mask);
  sigaction(SIGINT, &action, nullptr);
}

//----------------------------------------------------------------------------------------------------------------------

void Flush_Output()
{
  cout.flush();
  cerr.flush();
  fflush(nullptr);
}

//----------------------------------------------------------------------------------------------------------------------

// Something went wrong. Report it here unless a child already did, then end this process so that the whole chain ends.
void Fail(const char *in_message, int in_status = EXIT_ERROR_REPORTED)
{
  if (in_message != nullptr)
    cerr << "yagg generator: " << in_message << endl;

  if (getpid() == original_pid)
  {
    suppress_report = true;
    exit(1);
  }

  // Output is buffered, so keep the strings this process found
  Flush_Output();
  _exit(in_status);
}

}

//----------------------------------------------------------------------------------------------------------------------

bool Checkpoint::Fork(unsigned int in_production, const char *in_description, Outcome &out_outcome)
{
  if (shared == nullptr)
    Initialize();

  if (depth >= MAX_CHECKPOINT_DEPTH)
    Fail("too many action blocks in effect at once; giving up to avoid "
         "running out of processes. Mark actions YAGG_PURE or give them "
         "YAGG_UNDO blocks to fork less.");

  if (in_production >= MAX_PRODUCTIONS)
    in_production = MAX_PRODUCTIONS - 1;

  Production_Stats &stats = shared->productions[in_production];

  // Otherwise output still in a buffer would be printed by both processes
  Flush_Output();

  double fork_start = Now();

  pid_t pid = fork();

  if (pid < 0)
  {
    perror("yagg generator: fork failed");
    Fail(nullptr);
  }

  if (pid == 0)
  {
    // The child gets a copy of fork_start
    double elapsed = Now() - fork_start;
    shared->overhead += elapsed;
    stats.overhead += elapsed;
    shared->forks++;
    stats.forks++;

    if (stats.description[0] == '\0')
    {
      strncpy(stats.description, in_description, DESCRIPTION_LENGTH - 1);
      stats.description[DESCRIPTION_LENGTH - 1] = '\0';
    }

    depth++;
    if (depth > shared->max_depth)
      shared->max_depth = depth;

    // Ctrl-C should just end the processes below the original one
    signal(SIGINT, SIG_DFL);

    return true;
  }

  int status;

  while (waitpid(pid, &status, 0) < 0)
  {
    if (errno != EINTR)
    {
      perror("yagg generator: waitpid failed");
      Fail(nullptr);
    }

    if (interrupted && getpid() == original_pid)
    {
      Report();
      _exit(130);
    }
  }

  double elapsed = Now() - shared->exit_time;
  if (elapsed > 0)
  {
    shared->overhead += elapsed;
    stats.overhead += elapsed;
  }

  if (WIFSIGNALED(status))
  {
    if (WTERMSIG(status) == SIGINT)
    {
      if (getpid() == original_pid)
      {
        Report();
        _exit(130);
      }

      _exit(130);
    }

    char message[200];
    snprintf(message, sizeof(message),
             "a generator process was killed by signal %d (%s). Maybe an action "
             "block crashed?",
             WTERMSIG(status), strsignal(WTERMSIG(status)));
    Fail(message);
  }

  int code = WIFEXITED(status) ? WEXITSTATUS(status) : EXIT_ERROR_REPORTED;

  if (code == EXIT_ACTION_FAILED)
  {
    stats.failed++;
    out_outcome = ACTION_FAILED;
    return false;
  }

  if (code == EXIT_ACTION_UNDONE)
  {
    out_outcome = ACTION_UNDONE;
    return false;
  }

  if (code == EXIT_ERROR_REPORTED)
    Fail(nullptr);

  if (code == EXIT_FINISHED_EARLY)
  {
    if (getpid() == original_pid)
      exit(0);

    Flush_Output();
    _exit(EXIT_FINISHED_EARLY);
  }

  char message[200];
  snprintf(message, sizeof(message),
           "a generator process exited unexpectedly with status %d. Did an action "
           "block call exit()?",
           code);
  Fail(message, code == 0 ? EXIT_ERROR_REPORTED : code);

  return false;
}

//----------------------------------------------------------------------------------------------------------------------

void Checkpoint::Exit_Child(Outcome in_outcome, const bool *in_accessed, unsigned int in_accessed_count)
{
  Flush_Output();

  if (in_outcome == ACTION_FAILED)
  {
    if (in_accessed_count > MAX_ACCESSED)
      in_accessed_count = 0;

    for (unsigned int i = 0; i < in_accessed_count; i++)
      shared->accessed[i] = in_accessed[i];

    shared->accessed_count = in_accessed_count;
  }

  shared->exit_time = Now();

  _exit(in_outcome == ACTION_FAILED ? EXIT_ACTION_FAILED : EXIT_ACTION_UNDONE);
}

//----------------------------------------------------------------------------------------------------------------------

unsigned int Checkpoint::Get_Child_Accessed(bool *out_accessed, unsigned int in_max)
{
  unsigned int count = shared->accessed_count;
  if (count > in_max)
    count = in_max;

  for (unsigned int i = 0; i < count; i++)
    out_accessed[i] = shared->accessed[i];

  return count;
}

//----------------------------------------------------------------------------------------------------------------------

unsigned long Checkpoint::Count_String()
{
  if (shared == nullptr)
    return ++strings_before_forking;

  return ++shared->strings;
}

//----------------------------------------------------------------------------------------------------------------------

unsigned long Checkpoint::Strings_Printed()
{
  if (shared == nullptr)
    return strings_before_forking;

  return shared->strings;
}

//----------------------------------------------------------------------------------------------------------------------

void Checkpoint::Finish_Early()
{
  if (shared == nullptr || getpid() == original_pid)
    return;

  Flush_Output();
  shared->exit_time = Now();
  _exit(EXIT_FINISHED_EARLY);
}

//----------------------------------------------------------------------------------------------------------------------

unsigned int Checkpoint::Depth()
{
  return depth;
}
