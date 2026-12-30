#!/usr/bin/env perl
# What the three roles on the mutation path ask of their consumers, and who gets
# which half: k128, k137, k141, k144. Each was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';

#### from t/135-dependency-check-requires.t ####
{
  package T135;
  use Test::More;

use Path::Tiny qw( path );

use App::karr::Role::DependencyArgs;
use App::karr::Role::DependencyCheck;
use App::karr::Role::TaskMutation;

# Ticket #128. App::karr::Role::DependencyCheck called four methods it never
# declared -- store and find_task from check_dependencies, usage_error from the
# two set-time helpers, quiet from dependency_report -- and composed cleanly
# into anything at all:
#
#   $ perl -Ilib -e 'package Bare; use Moo;
#       with "App::karr::Role::DependencyCheck"; print "composed\n"'
#   composed
#
# It only worked because every consumer happened to bring the supplying roles
# along. App::karr::Role::TaskMutation composes this role, so the next command
# on the mutation path would have inherited the same four methods and found out
# at the moment a warning was due -- a "Can't locate object method" from inside
# a compare-and-swap callback, on the run where a dependency was unsatisfied and
# --json was off, rather than a composition error at compile time.
#
# The point of a `requires` is that it fails at composition, so that is what
# these tests reproduce: a consumer without the suppliers must not compose.
#
# Ticket #137 finished the job. #128 could not declare the fifth call, json,
# because one role carried two concerns: App::karr::Cmd::Create composed it for
# the two set-time helpers alone and has no --json, so requiring json refused a
# consumer that never reaches the reporting half. Splitting the set-time helpers
# out into App::karr::Role::DependencyArgs let both halves name every
# collaborator they have -- so this file no longer records an exception, it
# records that there is none.

my %REQUIRED = (

    # The reporting half: reads depends_on when a card is taken up and warns.
    # store for is_terminal_status, find_task to resolve each dependency id,
    # json and quiet to pick the channel the warning comes out of.
    'App::karr::Role::DependencyCheck' => [qw( find_task json quiet store )],

    # The set-time half: turns --depends-on & friends into validated ids.
    # usage_error to refuse the invocation, find_task to check each id exists --
    # deliberately the same lookup the reporting half resolves ids with --
    # and normalize_task_id to accept the house kNNN spelling before the
    # numeric check (ticket k301).
    'App::karr::Role::DependencyArgs' => [qw( find_task normalize_task_id usage_error )],
);

# A fresh package each time: Moo caches what it has applied to a class, and a
# second failed composition into the same name would not be the same experiment.
my $bare_seq = 0;

sub compose_bare {
    my ($role) = @_;
    my $pkg = 'BareConsumer' . ++$bare_seq;
    my $ok  = eval "package $pkg; use Moo; with '$role'; 1";
    return ( $ok, $@ );
}

subtest 'composing either half without its suppliers is a composition error' => sub {
    for my $role ( sort keys %REQUIRED ) {
        my ( $ok, $err ) = compose_bare($role);

        ok !$ok, "$role refuses a class that supplies none of them";
        like $err, qr/\bmissing\b/, '...and says so as a missing-method error';
        like $err, qr/\b\Q$_\E\b/, "...naming $_" for @{ $REQUIRED{$role} };
    }
};

subtest 'the requirement reaches consumers of TaskMutation' => sub {
    # This is the case the ticket is actually about: nobody writes `with
    # DependencyCheck` by hand on a new mutation command, they write `with
    # TaskMutation` and get it. Role::Tiny hands an unmet requires of a composed
    # role up to whoever composes the composer, so the error has to arrive here
    # too -- these four alongside the ones TaskMutation declares on its own
    # behalf since ticket #141, which the k141 part below is about.
    my ( $ok, $err ) = compose_bare('App::karr::Role::TaskMutation');

    ok !$ok, 'a bare consumer of TaskMutation refuses to compose too';
    like $err, qr/\b\Q$_\E\b/, "...naming $_"
        for @{ $REQUIRED{'App::karr::Role::DependencyCheck'} };

    # And only that half: since #137 the mutation path no longer drags the
    # set-time contract along, so a command that changes a status is not asked
    # for the collaborator only option parsing needs.
    unlike $err, qr/\busage_error\b/,
        'and not usage_error, which only the set-time half needs';
};

subtest 'a consumer that supplies them still gets the role' => sub {
    # The negative tests above are only worth something if the requirement is
    # satisfiable -- otherwise they would pass just as well against a role that
    # cannot be composed at all. The four this file is about, plus the three
    # TaskMutation declares on its own behalf since ticket #141 (git, save_task,
    # log_task_write); the k141 part below is where that list is the
    # subject rather than the toll.
    my $ok = eval q{
        package StubConsumer;
        use Moo;
        sub store          { }
        sub find_task      { }
        sub json           { }
        sub quiet          { }
        sub git            { }
        sub save_task      { }
        sub log_task_write { }
        with 'App::karr::Role::TaskMutation';
        1;
    };
    ok $ok, 'the stubs are enough to compose TaskMutation' or diag $@;

    ok( StubConsumer->can($_), "...and it has ->$_" )
        for qw( check_dependencies dependency_report apply_status_change
                update_task_guarded );

    # The other half is not part of that bargain any more. A mutation command
    # never parses a dependency option -- only create and edit do -- and #137 is
    # what stopped it inheriting the helpers to do so anyway.
    ok( !StubConsumer->can($_), "...and not ->$_, which is the set-time half" )
        for qw( parse_dependency_ids assert_dependencies_exist );
};

subtest 'every command that composes either role today still composes it' => sub {
    # Moo reports a missing requires when the class is compiled, so loading each
    # consumer is the whole test: a name added to the list that one of them does
    # not have breaks `karr <cmd>` outright, not just this file.
    for my $cmd (qw( Create Move Edit Handoff Pick Delete Archive )) {
        my $pkg = "App::karr::Cmd::$cmd";
        ok eval("require $pkg; 1"), "App::karr::Cmd::$cmd composes" or diag $@;
    }
};

subtest 'each half declares everything it calls, with nothing left over' => sub {
    # A requires list is only as good as its last edit: the next `$self->foo` in
    # either role would put the hole back without touching anything below. So
    # read the calls out of the source and hold the declaration against them.
    for my $role ( sort keys %REQUIRED ) {
        ( my $inc_key = "$role.pm" ) =~ s{::}{/}g;
        my $file = path( $INC{$inc_key} );
        ok $file->exists, "found the source of $role to read" or next;

        my $src = $file->slurp_utf8;
        # POD and comments carry example code -- `$self->parse_dependency_ids(
        # '--depends-on', $self->depends_on )` among them -- and prose that
        # mentions method names. The declaration is about what actually executes.
        $src =~ s/^=\w+.*?^=cut\b.*?$//msg;
        $src =~ s/^\s*#.*$//mg;

        my %called = map { $_ => 1 } $src =~ /\$self->(\w+)/g;
        my %own = map { $_ => 1 } ( $src =~ /^sub (\w+)/mg, $src =~ /^has (\w+)/mg );

        my %declared =
          map { $_ => 1 } @{ $Role::Tiny::INFO{$role}{requires} || [] };

        is_deeply [ sort keys %declared ], [ sort @{ $REQUIRED{$role} } ],
            "$role declares exactly the expected requires";

        my @undeclared = sort grep { !$own{$_} && !$declared{$_} } keys %called;

        # Empty, and it stays empty: a new call on either half is a method
        # nobody promised the role would have, and the fix is to require it --
        # not to add it here. There is no consumer left that composes half a
        # role's methods, which is what forced the one exception this list used
        # to hold (json, until #137).
        is_deeply \@undeclared, [],
            "$role leaves no call undeclared";
    }
};

subtest 'the split is what lets DependencyCheck require json' => sub {
    # App::karr::Cmd::Create is the consumer that used to keep json out of the
    # list: it composed the whole role for the two set-time helpers and never
    # reached dependency_report, so requiring json would have refused a command
    # that was using the role correctly. It now composes the set-time half only.
    require App::karr::Cmd::Create;

    ok( App::karr::Cmd::Create->can($_), "create supplies ->$_" )
        for @{ $REQUIRED{'App::karr::Role::DependencyArgs'} };

    ok( App::karr::Cmd::Create->can('parse_dependency_ids'),
        'and it has the set-time half it composes the role for' );

    # Ticket #268 gave create its own ->json: Role::Output, for the created
    # card's own output in the same shape `karr show --json` uses. That is a
    # different json than the one DependencyCheck requires, and does not
    # change the invariant this subtest is about -- a create still cannot
    # have a dependency warning to emit, because the card does not exist
    # until it is written, so it must not carry the emitting half at all,
    # json or no json.
    ok( App::karr::Cmd::Create->can('json'),
        'create has ->json now (#268), for its own card output' );
    ok( !App::karr::Cmd::Create->can($_),
        "but still no ->$_ -- the DependencyCheck half it never composes" )
        for qw( check_dependencies dependency_report );

    # The commands that do reach the reporting half all bring json, which is
    # what makes requiring it safe rather than merely legal.
    for my $cmd (qw( Edit Move Pick Handoff Delete Archive )) {
        my $pkg = "App::karr::Cmd::$cmd";
        require_ok($pkg) or next;
        ok( $pkg->can('json'), "$cmd supplies the ->json it reports through" );
    }
};
}

#### from t/140-dependency-role-split.t ####
{
  package T140Split;
  use Test::More;

use App::karr::Role::DependencyArgs;
use App::karr::Role::DependencyCheck;
use App::karr::Role::TaskMutation;

# Ticket #137. One role carried two concerns with two different contracts:
#
#   set-time     parse_dependency_ids, assert_dependencies_exist
#                turn --depends-on & friends into ids, refuse the invocation
#                consumers: create, edit
#
#   report-time  check_dependencies, dependency_report
#                read depends_on when a card is taken up, warn, proceed
#                consumers: TaskMutation (move/edit/delete/archive/handoff),
#                           pick
#
# The cost was concrete, not aesthetic. App::karr::Cmd::Create composed the
# whole role for the set-time half and has no --json, so the reporting half's
# call to $self->json could not go on the requires line #128 added:
#
#   $ perl -Ilib -e 'use App::karr::Role::DependencyCheck;
#       push @{ $Role::Tiny::INFO{"App::karr::Role::DependencyCheck"}{requires} },
#         "json";
#       require App::karr::Cmd::Create'
#   Can't apply App::karr::Role::DependencyCheck to App::karr::Cmd::Create
#     - missing json at lib/App/karr/Cmd/Create.pm line 15.
#
# And create inherited check_dependencies/dependency_report -- two methods it
# must never call, because a card that does not exist yet cannot be taken up.
#
# The requires lines themselves are t/135-dependency-check-requires.t's subject.
# This file is about the split: which half each consumer gets, and that neither
# half brings the other along.

my %SET_TIME    = map { $_ => 1 } qw( parse_dependency_ids assert_dependencies_exist );
my %REPORT_TIME = map { $_ => 1 } qw( check_dependencies dependency_report
                                      _dependency_warnings );

# What each command is entitled to, and by the same token what it must not have.
# `edit` is the only one on both lists: it parses --add-depends-on and takes the
# warning path through --status, and since the split those arrive from two
# different roles.
my %EXPECTED = (
    Create  => ['set'],
    Edit    => [ 'set', 'report' ],
    Move    => ['report'],
    Pick    => ['report'],
    Handoff => ['report'],
    Delete  => ['report'],
    Archive => ['report'],
);

subtest 'the two roles share no method' => sub {
    # The split is only a split if it actually divided them. A method left
    # behind in both packages would compose from whichever role won and the
    # consumers would look right by accident.
    my %args  = _subs_of('App::karr::Role::DependencyArgs');
    my %check = _subs_of('App::karr::Role::DependencyCheck');

    is_deeply [ sort keys %args ], [ sort keys %SET_TIME ],
        'DependencyArgs holds the set-time helpers and nothing else';

    is_deeply [ sort keys %check ], [ sort keys %REPORT_TIME ],
        'DependencyCheck holds the reporting half and nothing else';

    my @both = sort grep { $check{$_} } keys %args;
    is_deeply \@both, [], 'and no name is defined in both roles'
        or diag "in both: @both";
};

subtest 'every command gets the half it uses, and only that half' => sub {
    for my $cmd ( sort keys %EXPECTED ) {
        my $pkg = "App::karr::Cmd::$cmd";
        require_ok($pkg) or next;

        my %want = map { $_ => 1 } @{ $EXPECTED{$cmd} };

        for my $method ( sort keys %SET_TIME ) {
            is !!$pkg->can($method), !!$want{set},
                sprintf( '%s %s ->%s', $cmd, $want{set} ? 'has' : 'has no', $method );
        }
        for my $method ( sort keys %REPORT_TIME ) {
            is !!$pkg->can($method), !!$want{report},
                sprintf( '%s %s ->%s', $cmd, $want{report} ? 'has' : 'has no', $method );
        }
    }
};

subtest 'create is the consumer the split was for' => sub {
    # It is what kept json off the requires line, so its shape is the one that
    # regresses first: a `with 'App::karr::Role::DependencyCheck'` put back on
    # create would fail to compile now, and a create that quietly lost the
    # set-time half would take a bad --depends-on all the way to the write.
    require App::karr::Cmd::Create;

    ok( App::karr::Cmd::Create->does('App::karr::Role::DependencyArgs'),
        'create does the set-time role' );
    ok( !App::karr::Cmd::Create->does('App::karr::Role::DependencyCheck'),
        'and not the reporting role' );
};

subtest 'edit is the only command that composes both halves' => sub {
    require App::karr::Cmd::Edit;

    ok( App::karr::Cmd::Edit->does('App::karr::Role::DependencyArgs'),
        'edit does the set-time role, for --add/--remove-depends-on' );
    ok( App::karr::Cmd::Edit->does('App::karr::Role::DependencyCheck'),
        '...and the reporting role, for --status' );

    # Through TaskMutation, not by naming it: edit --status goes down the same
    # apply_status_change path as move, which is where the check is called.
    ok( App::karr::Role::TaskMutation->can('apply_status_change'),
        'and it is TaskMutation that brings the second one' );

    for my $cmd (qw( Move Pick Handoff Delete Archive )) {
        my $pkg = "App::karr::Cmd::$cmd";
        require_ok($pkg) or next;
        ok( !$pkg->does('App::karr::Role::DependencyArgs'),
            "$cmd does not compose the set-time role it has no options for" );
    }
};

subtest 'the mutation role carries the reporting half only' => sub {
    # TaskMutation is how five commands get the check without asking for it, and
    # how they used to get the set-time helpers too. A consumer of it must be
    # asked for the reporting collaborators and no others.
    ok( Role::Tiny::does_role( 'App::karr::Role::TaskMutation',
            'App::karr::Role::DependencyCheck' ),
        'TaskMutation composes DependencyCheck' );
    ok( !Role::Tiny::does_role( 'App::karr::Role::TaskMutation',
            'App::karr::Role::DependencyArgs' ),
        'and not DependencyArgs' );
};

# What a role composes into a consumer: every sub in its package except the
# sugar `use Moo::Role` puts there, which a role that declares nothing lists.
# Role::Tiny's own record of the sugar is private and differs between versions.
# `has` generates its accessor into the role package too, so
# _dependency_warnings comes out of this the same way a `sub` does.
{
    package T140::BareRole;
    use Moo::Role;
}

sub _defined_subs {
    my ($pkg) = @_;
    no strict 'refs';
    return grep { defined &{"${pkg}::$_"} } keys %{"${pkg}::"};
}

sub _subs_of {
    my ($pkg) = @_;
    my %sugar = map { $_ => 1 } _defined_subs('T140::BareRole');
    return map { $_ => 1 } grep { !$sugar{$_} } _defined_subs($pkg);
}
}

#### from t/142-task-mutation-requires.t ####
{
  package T142;
  use Test::More;

use Path::Tiny qw( path );

use App::karr::Role::TaskMutation;

# Ticket #141, the third and last module in the run #128 started.
# App::karr::Role::DependencyCheck declared nothing it called on its consumer;
# #128 fixed that and #137 finished it. The role that composes it --
# App::karr::Role::TaskMutation -- still declared nothing at all, while calling
# five methods on whoever composed it:
#
#   run_batch             $self->json
#   update_task_guarded   $self->git, $self->save_task
#   delete_task_guarded   $self->git, $self->log_task_write
#   apply_status_change   $self->store
#
# Nothing was broken, because every real command on the mutation path composes
# App::karr::Role::BoardAccess and App::karr::Role::Output and so brings all
# five along. That is the accident, not the guarantee: the next command to reach
# for update_task_guarded would have inherited a compare-and-swap loop whose
# collaborators nobody had checked for, and found out from inside the callback
# as a "Can't locate object method".
#
# The ticket proposed six names. It is five: check_claim is not the consumer's
# to supply. It comes from App::karr::Role::ClaimTimeout, which this role
# composes, exactly as check_dependencies comes from DependencyCheck -- see the
# third subtest for why declaring either would be worse than leaving it out.

# What the role declares on its own behalf, and who supplies each: git and store
# from App::karr::Role::BoardDiscovery, save_task and log_task_write from
# App::karr::Role::BoardAccess, json from App::karr::Role::Output.
my @DECLARED = qw( git json log_task_write save_task store );

# What it inherits as a requirement from the role it composes, over and above
# its own list (store and json are on both). Role::Tiny hands an unmet requires
# of a composed role up to whoever composes the composer, so a consumer of
# TaskMutation has to satisfy these too -- t/135-dependency-check-requires.t is
# where they are the subject.
my @INHERITED = qw( find_task quiet );

my @ALL = sort( @DECLARED, @INHERITED );

# A fresh package every time: Moo caches what it has applied to a class, so a
# second composition into the same name would not be the same experiment.
my $seq = 0;

sub compose_with {
    my (@supplied) = @_;
    my $pkg  = 'MutationStub' . ++$seq;
    my $subs = join "\n", map {"sub $_ { }"} @supplied;
    my $ok   = eval "package $pkg; use Moo; $subs;
                     with 'App::karr::Role::TaskMutation'; 1";
    return ( $ok, $@, $pkg );
}

subtest 'the role declares every call it makes on its consumer' => sub {
    # A requires list is only as good as its last edit, and this one went four
    # tickets without existing at all. So read the calls out of the source and
    # hold the declaration against them, rather than trusting the list.
    my $file = path( $INC{'App/karr/Role/TaskMutation.pm'} );
    ok $file->exists, 'found the source of the role to read' or return;

    my $src = $file->slurp_utf8;
    # POD and comments carry example code -- `$self->check_claim( $task,
    # $self->claim )` among them, and $self->claim is a method no consumer is
    # asked for. The declaration is about what actually executes.
    $src =~ s/^=\w+.*?^=cut\b.*?$//msg;
    $src =~ s/^\s*#.*$//mg;

    my %called = map { $_ => 1 } $src =~ /\$self->(\w+)/g;

    # Its own methods are whatever the role package can do: the subs defined in
    # it, and -- the part a `^sub` scan would miss -- the ones the composed
    # roles installed there. check_claim and check_dependencies arrive that way.
    my %own = map { $_ => 1 }
      grep { App::karr::Role::TaskMutation->can($_) } keys %called;

    # Read out of the role rather than restated here, so removing the requires
    # line fails this subtest instead of only the composition ones below. json
    # appears twice -- once from this role, once handed up by DependencyCheck --
    # which is intended and why this is a set.
    my %declared =
      map { $_ => 1 } @{ $Role::Tiny::INFO{'App::karr::Role::TaskMutation'}
          {requires} || [] };

    is_deeply [ sort keys %declared ], \@ALL,
        'the role asks its consumer for exactly the expected names';

    my @undeclared = sort grep { !$own{$_} && !$declared{$_} } keys %called;

    # Empty, and it stays empty: a new $self->foo in this role is a method
    # nobody promised the consumer would have, and the fix is to require it --
    # not to add it here.
    is_deeply \@undeclared, [], 'no call is left undeclared'
        or diag "undeclared: @undeclared";

    # And the other direction, so the list cannot grow names the role never
    # calls: everything declared is either called here or by the composed role.
    my @unused = sort grep { !$called{$_} } @DECLARED;
    is_deeply \@unused, [], 'and nothing is declared that the role never calls'
        or diag "unused: @unused";
};

subtest 'a consumer that supplies none of them will not compose' => sub {
    # The whole point of a requires is that it fails at composition time rather
    # than from inside a compare-and-swap callback on the one run where it
    # mattered. Before #141 this composed cleanly:
    #
    #   $ perl -Ilib -e 'package Bare; use Moo;
    #       with "App::karr::Role::TaskMutation"; print "composed\n"'
    my ( $ok, $err ) = compose_with();

    ok !$ok, 'a bare consumer of TaskMutation refuses to compose';
    like $err, qr/\bmissing\b/, '...and says so as a missing-method error';
    like $err, qr/\b\Q$_\E\b/, "...naming $_" for @DECLARED;
};

subtest 'every declared name is load-bearing' => sub {
    # Drop one name at a time. Each has to be the difference between composing
    # and not -- which is what a declaration that cannot fail would flunk, and
    # is the guard against putting check_claim or check_dependencies on the
    # list. Role::Tiny installs a role's methods into the consumer *before* it
    # checks the requires (role_application_steps), so requiring a name the role
    # supplies itself passes for every consumer, forever: it reads as a checked
    # promise and is not one.
    for my $missing (@ALL) {
        my @supplied = grep { $_ ne $missing } @ALL;
        my ( $ok, $err ) = compose_with(@supplied);

        ok !$ok, "a consumer without ->$missing does not compose";
        like $err, qr/\b\Q$missing\E\b/, "...and the error names $missing";
    }

    my ($ok) = compose_with(@ALL);
    ok $ok, 'and the full set composes, so the list is satisfiable';
};

subtest 'check_claim and check_dependencies are the role\'s own' => sub {
    # The two calls the ticket's list got wrong. Both come from a composed role,
    # so a consumer is never asked for them -- and must not be, per the subtest
    # above.
    my ( $ok, $err, $pkg ) = compose_with(@ALL);
    ok $ok, 'a consumer supplying neither still composes' or diag $err;

    ok( $pkg->can($_), "...and is handed ->$_ by the composition" )
        for qw( check_claim check_dependencies );

    ok( App::karr::Role::TaskMutation->can($_),
        "the role package itself holds ->$_" )
        for qw( check_claim check_dependencies );

    ok( Role::Tiny::does_role( 'App::karr::Role::TaskMutation', $_ ),
        "because it composes $_" )
        for map { "App::karr::Role::$_" } qw( ClaimTimeout DependencyCheck );
};

subtest 'every command on the mutation path supplies all of them' => sub {
    # Moo reports an unmet requires when the class is compiled, so loading each
    # one is most of the test: a name added to the list that a command does not
    # have breaks `karr <cmd>` outright, not just this file. The ->can loop is
    # what says which name, instead of leaving it to a compile error.
    for my $cmd (qw( Move Edit Handoff Delete Archive )) {
        my $pkg = "App::karr::Cmd::$cmd";
        require_ok($pkg) or next;
        ok( $pkg->can($_), "$cmd supplies ->$_" ) for @ALL;
    }
};
}

#### from t/147-claim-timeout-requires.t ####
{
  package T147;
  use Test::More;

use Path::Tiny qw( path );

use App::karr::Role::ClaimTimeout;

# Ticket #144, the last module in the run ticket #128 started.
# App::karr::Role::DependencyCheck declared nothing it called on its consumer;
# #128 fixed that, #137 finished it when it split off
# App::karr::Role::DependencyArgs, and #141 did the same for
# App::karr::Role::TaskMutation. This role -- the third on the mutation path,
# and the one that owns karr's single claim-ownership rule -- still declared
# nothing at all, while claim_timeout_secs called one method on whoever composed
# it:
#
#   claim_timeout_secs    $self->store
#
# Nothing was broken, because every consumer composes
# App::karr::Role::BoardAccess and so brings App::karr::Role::BoardDiscovery's
# store along. That is the accident, not the guarantee: check_claim was handed
# out to anything that asked, and a consumer without store would have found out
# from inside a mutation, as a "Can't locate object method", on the one run where
# a task was actually claimed by somebody else.
#
# One name is the whole list, and the interesting part of this file is why it is
# not more -- see the third and fourth subtests.

# What the role declares, and who supplies it: store is
# App::karr::Role::BoardDiscovery's attribute, which consumers get through
# App::karr::Role::BoardAccess; json is App::karr::Role::Output's option and
# quiet is App::karr::Role::SyncLifecycle's, both of which every consumer of
# this role composes.
#
# json and quiet arrived with ticket #177, which gave check_claim a second job:
# it records the expired claim it lets a caller step over, and
# expired_claim_report emits that on the channels every other karr warning uses
# (STDERR, the --json payload, silenced by --quiet). That is a widening of a
# one-name contract, deliberately -- see the comment on the requires line
# itself for why it did not have to become the kind of role split ticket #137
# made of App::karr::Role::DependencyCheck.
my @DECLARED = qw( store json quiet );

# Unlike App::karr::Role::TaskMutation, this role composes no role at all (the
# fourth subtest checks that, since it is what makes the list this short), so
# there is nothing handed up from a composed role the way DependencyCheck's
# find_task and quiet reach consumers of TaskMutation in
# the k141 part above. What it declares is all a consumer must have.
my @ALL = sort @DECLARED;

# A fresh package every time: Moo caches what it has applied to a class, so a
# second composition into the same name would not be the same experiment.
my $seq = 0;

sub compose_with {
    my (@supplied) = @_;
    my $pkg  = 'TimeoutStub' . ++$seq;
    my $subs = join "\n", map {"sub $_ { }"} @supplied;
    my $ok   = eval "package $pkg; use Moo; $subs;
                     with 'App::karr::Role::ClaimTimeout'; 1";
    return ( $ok, $@, $pkg );
}

subtest 'the role declares every call it makes on its consumer' => sub {
    # A requires list is only as good as its last edit, and this one went the
    # whole life of the role without existing. So read the calls out of the
    # source and hold the declaration against them, rather than trusting the
    # list above -- or the ticket, whose count for #141 was wrong.
    my $file = path( $INC{'App/karr/Role/ClaimTimeout.pm'} );
    ok $file->exists, 'found the source of the role to read' or return;

    my $src = $file->slurp_utf8;
    # POD and comments carry example code, and here that is not hypothetical:
    # the =method check_claim synopsis is `$self->check_claim( $task,
    # $self->claim )`, and claim is a command's own option, not something this
    # role ever asks a consumer for. A scan that kept the POD would demand it.
    $src =~ s/^=\w+.*?^=cut\b.*?$//msg;
    $src =~ s/^\s*#.*$//mg;

    my %called = map { $_ => 1 } $src =~ /\$self->(\w+)/g;

    ok !$called{claim}, 'the POD-only $self->claim is not read as a call';

    # Its own methods are whatever the role package can do. For
    # App::karr::Role::TaskMutation that means more than a `^sub` scan would
    # find, because composed roles install into it; here it happens to be just
    # the subs in this file, which is the fourth subtest's point.
    my %own = map { $_ => 1 }
      grep { App::karr::Role::ClaimTimeout->can($_) } keys %called;

    # Read out of the role rather than restated here, so removing the requires
    # line fails this subtest instead of only the composition ones below.
    my %declared =
      map { $_ => 1 } @{ $Role::Tiny::INFO{'App::karr::Role::ClaimTimeout'}
          {requires} || [] };

    is_deeply [ sort keys %declared ], \@ALL,
        'the role asks its consumer for exactly the expected names';

    my @undeclared = sort grep { !$own{$_} && !$declared{$_} } keys %called;

    # Empty, and it stays empty: a new $self->foo in this role is a method
    # nobody promised the consumer would have, and the fix is to require it --
    # not to add it to this test.
    is_deeply \@undeclared, [], 'no call is left undeclared'
        or diag "undeclared: @undeclared";

    # And the other direction, so the list cannot grow names the role never
    # calls.
    my @unused = sort grep { !$called{$_} } @DECLARED;
    is_deeply \@unused, [], 'and nothing is declared that the role never calls'
        or diag "unused: @unused";
};

subtest 'a consumer that supplies none of them will not compose' => sub {
    # The whole point of a requires is that it fails at composition time rather
    # than the first time a claimed task reaches check_claim. Before #144 this
    # composed cleanly:
    #
    #   $ perl -Ilib -e 'package Bare; use Moo;
    #       with "App::karr::Role::ClaimTimeout"; print "composed\n"'
    #
    # The TimeoutConsumer in t/223 was exactly that class, and had to
    # be given a store stub in the same change.
    my ( $ok, $err ) = compose_with();

    ok !$ok, 'a bare consumer of ClaimTimeout refuses to compose';
    like $err, qr/\bmissing\b/, '...and says so as a missing-method error';
    like $err, qr/\b\Q$_\E\b/, "...naming $_" for @DECLARED;
};

subtest 'every declared name is load-bearing' => sub {
    # Drop one name at a time. Each has to be the difference between composing
    # and not -- which is what a declaration that cannot fail would flunk, and
    # is the guard against putting one of this role's own subs on the list.
    # Role::Tiny installs a role's methods into the consumer *before* it checks
    # the requires (role_application_steps), so requiring a name the role
    # supplies itself passes for every consumer, forever: it reads as a checked
    # promise and is not one. That is how #141's proposed list of six turned out
    # to be five.
    #
    # This loop was the bare case while the list held one name; ticket #177
    # added the second and third, which is the day it was written for -- each of
    # json and quiet now has to be the difference between composing and not, on
    # its own.
    for my $missing (@ALL) {
        my @supplied = grep { $_ ne $missing } @ALL;
        my ( $ok, $err ) = compose_with(@supplied);

        ok !$ok, "a consumer without ->$missing does not compose";
        like $err, qr/\b\Q$missing\E\b/, "...and the error names $missing";
    }

    my ($ok) = compose_with(@ALL);
    ok $ok, 'and the full set composes, so the list is satisfiable';
};

subtest 'the parsing and claim helpers are the role\'s own' => sub {
    # Why the list is one name and not five. Every other $self-> call in the
    # role reaches a sub defined in the role, so a consumer is never asked for
    # one -- and must not be, per the subtest above.
    my ( $ok, $err, $pkg ) = compose_with(@ALL);
    ok $ok, 'a consumer supplying the declared names composes' or diag $err;

    my @OWN = qw( _parse_timeout _parse_claim_stamp _claim_expired
                  claim_timeout_secs claim_held check_claim
                  expired_claim_report _expired_claims );

    ok( $pkg->can($_), "...and is handed ->$_ by the composition" ) for @OWN;

    ok( App::karr::Role::ClaimTimeout->can($_),
        "the role package itself holds ->$_" ) for @OWN;

    # And it holds them because they are written here, not because a composed
    # role installed them. This is where App::karr::Role::TaskMutation differs:
    # its check_claim and check_dependencies arrive from the two roles it
    # composes, which is why they are off its list too but for a different
    # reason. This role composes nothing, so "own" has only the one meaning --
    # and if a `with` ever appears above, the first subtest's ->can filter will
    # quietly start excusing the new role's methods, which is correct but worth
    # knowing.
    my %applied = %{ $Role::Tiny::APPLIED_TO{'App::karr::Role::ClaimTimeout'}
          || {} };
    delete $applied{'App::karr::Role::ClaimTimeout'};
    is_deeply [ sort keys %applied ], [],
        'the role composes no other role';
};

subtest 'every consumer of the role supplies it' => sub {
    # Moo reports an unmet requires when the class is compiled, so loading each
    # one is most of the test: a name added to the list that a command does not
    # have breaks `karr <cmd>` outright, not just this file. The ->can loop is
    # what says which name, instead of leaving it to a compile error.
    #
    # Pick, Unlock and List compose App::karr::Role::ClaimTimeout by name; the
    # rest get it through App::karr::Role::TaskMutation, and Role::Tiny hands an
    # unmet requires of a composed role up to whoever composes the composer, so
    # the requirement reaches them just the same. All of them satisfy it the
    # same way, via App::karr::Role::BoardAccess.
    #
    # List is the one that writes nothing: it composes the role for claim_held
    # alone, so `karr list --unclaimed` and `karr pick` cannot disagree about
    # which cards are free (#252). It still has to supply all three names, and
    # json and quiet are the interesting ones there -- a read-only command has
    # no use for expired_claim_report and could plausibly have been given the
    # role without them.
    for my $cmd (qw( Pick Unlock List Move Edit Handoff Delete Archive )) {
        my $pkg = "App::karr::Cmd::$cmd";
        require_ok($pkg) or next;
        ok( $pkg->can($_), "$cmd supplies ->$_" ) for @ALL;
    }
};
}

done_testing;
