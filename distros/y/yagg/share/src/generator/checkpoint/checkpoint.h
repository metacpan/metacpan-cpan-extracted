#ifndef CHECKPOINT_H
#define CHECKPOINT_H

// Checkpointing with fork(), so that action blocks with side effects don't
// need unaction blocks.
//
// Before a production's action runs, the generator forks. The child runs the
// action and carries on generating strings, while the parent waits. If the
// action calls yyerror, the child exits at once and the parent carries on as
// if the action had never run. Otherwise, when the generator later needs to
// undo the action, the child exits and the parent resumes with its memory
// exactly as it was before the action ran.
//
// Only one process runs at a time. The others form a single chain of parents,
// each blocked waiting for its child, as deep as the number of actions in
// effect for the current string.
//
// Counters live in memory shared by every process in the chain, so that the
// original process can report at exit how much time went to forking, and
// which productions forked most.

namespace Checkpoint
{

// How a child process told its parent why it ended.
enum Outcome
{
  ACTION_FAILED,   // The action called yyerror. Carry on without it.
  ACTION_UNDONE    // The action was in effect and is now undone.
};

// Fork before running the action of the given production. Returns true in
// the child, which should run the action. Returns false in the parent once
// the child has ended, and sets out_outcome to say why.
bool Fork(unsigned int in_production, const char *in_description,
          Outcome &out_outcome);

// In a child: end this process, telling the parent why. The accessed flags
// are copied back to the parent when the action failed, so that the
// skip-to-touched-variable optimization still works.
void Exit_Child(Outcome in_outcome, const bool *in_accessed = 0,
                unsigned int in_accessed_count = 0);

// In a parent, after Fork returned ACTION_FAILED: copy the child's accessed
// flags. Returns how many flags were copied.
unsigned int Get_Child_Accessed(bool *out_accessed, unsigned int in_max);

// Count a printed string, and return how many have been printed in all.
// Ordinary variables can't count them: a forked process's changes are lost
// when it exits.
unsigned long Count_String();

// How many strings have been printed in all
unsigned long Strings_Printed();

// Stop generating before the search is over, such as after the number of
// strings asked for with -n, in a grammar that can't be sampled. In a forked process this ends the whole chain,
// and the original process exits normally. In the original process it
// returns.
void Finish_Early();

// The number of actions in effect in this process, which is the depth of
// the process chain below the original process.
unsigned int Depth();

}

#endif // CHECKPOINT_H
