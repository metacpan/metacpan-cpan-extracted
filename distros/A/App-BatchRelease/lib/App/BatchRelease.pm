package App::BatchRelease 0.001;

# ABSTRACT: Release, in one run, every Dist::Zilla distribution of a set of checkouts whose work is not all on CPAN

use 5.040;
no autovivification;
use warnings FATAL => 'all';
use re '/aasx';
use Mojo::Base -base, -signatures;

use Config::INI::Reader();
use Getopt::Long();
use List::Util();
use MCE::Loop;
use Mojo::File();
use Pod::Usage();

use Dist::Conformance();

use App::BatchRelease::Credentials();
use App::BatchRelease::MetaCPAN();
use App::BatchRelease::Prereqs();
use App::BatchRelease::Prompt();
use App::BatchRelease::Release();
use App::BatchRelease::Source::Git();
use App::BatchRelease::State();


has cpan            => sub { App::BatchRelease::MetaCPAN->new };
has credentials     => sub { App::BatchRelease::Credentials->new };
has dry_run         => 0;
has conformant_only => 0;
has yes             => 0;
has check_login     => 1;
has pull_latest     => 0;
has jobs            => 8;
has authors         => sub { [] };

# The answers that confirm a release.
our %YES = map { $_ => 1 } qw{y yes};


sub run ( $self, @arguments ) {
    my %options;
    my $parsed  = Getopt::Long::GetOptionsFromArray( \@arguments, \%options, qw{dry-run|n conformant-only credentials yes|y skip-login-check pull-latest jobs|j=i author=s@ help|h} );
    my $problem = !$parsed ? q{} : $options{help} ? undef : !@arguments ? "Name at least one checkout.\n" : !$options{author} ? "Name your PAUSE ID with --author.\n" : undef;
    if ( defined $problem || $options{help} ) {
        Pod::Usage::pod2usage( -message => $problem, -exitval => 'NOEXIT', -verbose => 1, -output => defined $problem ? \*STDERR : \*STDOUT );
        return defined $problem ? 2 : 0;
    }
    $self->dry_run( $options{'dry-run'}                 // 0 );
    $self->conformant_only( $options{'conformant-only'} // 0 );
    $self->yes( $options{yes}                           // 0 );
    $self->check_login( $options{'skip-login-check'} ? 0 : 1 );
    $self->pull_latest( $options{'pull-latest'} // 0 );
    $self->jobs( $options{jobs} ) if defined $options{jobs};
    $self->authors( [ map { uc } @{ $options{author} } ] );

    my $result = eval {
        $self->credentials->load if $options{credentials} && !$self->dry_run;
        my $plan = $self->check_all( $self->plan(@arguments) );
        print listing( $plan, $self->dry_run ? 'Would release' : 'To release' );
        return 0 if $self->dry_run;
        return 0 if !@{ $plan->{release} };
        if ( !$self->yes && !$self->confirm($plan) ) {
            print "Nothing was released.\n";
            return 0;
        }
        $self->credentials->ask;
        $self->credentials->check_with_pause if $self->check_login;
        my $outcome = $self->release_all($plan);
        print summary($outcome);
        return @{ $outcome->{failed} } ? 1 : 0;
    };
    return $result if defined $result;
    warn $@;
    return 2;
}


sub plan ( $self, @paths ) {
    my ( %due, %graph, @skipped );
    for my $entry ( $self->inspect_all(@paths) ) {
        my $prereqs = delete $entry->{prereqs};
        if ( defined $entry->{skip} ) {
            push @skipped, $entry;
        }
        elsif ( my $first = $due{ $entry->{name} } ) {
            push @skipped, { %$entry, skip => "$first->{path} is a checkout of the same distribution, and comes first" };
        }
        else {
            $due{ $entry->{name} }   = $entry;
            $graph{ $entry->{name} } = $prereqs;
        }
    }
    my $order = App::BatchRelease::Prereqs::order( \%graph );
    for my $name ( sort keys %{ $order->{cycles} } ) {
        push @skipped, { %{ $due{$name} }, skip => 'its requirements form a cycle with ' . join( ', ', @{ $order->{cycles}{$name} } ) . ' of this batch, so no order puts each after the ones it requires' };
    }
    for my $name ( sort keys %{ $order->{blocked} } ) {
        push @skipped, { %{ $due{$name} }, skip => 'requires ' . join( ', ', @{ $order->{blocked}{$name} } ) . ' of this batch, which cannot be released, because of a cycle of requirements' };
    }
    my @release = map { +{ %{ $due{$_} }, needs => $order->{needs}{$_} } } @{ $order->{order} };
    return { release => \@release, skipped => \@skipped };
}


sub inspect_all ( $self, @paths ) {
    my $inspect = sub ($path) {
        my $entry = eval { $self->inspect($path) } // return { path => $path, skip => 'its check failed: ' . first_line($@) };
        return $entry if defined $entry->{skip};
        my $prereqs = eval { +{ provides => App::BatchRelease::Prereqs::provides($path), requires => App::BatchRelease::Prereqs::requires($path) } };
        return { %$entry, skip    => 'its requirements could not be read: ' . first_line($@) } if !$prereqs;
        return { %$entry, prereqs => $prereqs };
    };
    my $workers = List::Util::min( $self->jobs, scalar @paths );
    if ( $workers < 2 ) {
        my @entries;
        for my $path (@paths) {
            push @entries, $inspect->($path);
        }
        return @entries;
    }

    MCE::Loop->init( max_workers => $workers, chunk_size => 1 );
    my %by_chunk = MCE::Loop->run(
        sub ( $, $chunk, $chunk_id ) {

            # The die handler of an MCE worker that starts in an eval, as run does,
            # ends the worker on a die caught more than 7 frames below an eval.
            local $SIG{__DIE__} = 'DEFAULT';
            MCE->gather( $chunk_id, $inspect->( $chunk->[0] ) );
        },
        \@paths
    );
    MCE::Loop->finish;
    return map { $by_chunk{$_} // { path => $paths[ $_ - 1 ], skip => 'the process that checked it ended before it gave an answer' } } 1 .. @paths;
}


sub inspect ( $self, $path ) {
    my %entry = ( path => $path );
    return { %entry, skip => 'not a directory' }                                      if !-d $path;
    return { %entry, skip => 'no dist.ini, so it is not a Dist::Zilla distribution' } if !-e "$path/dist.ini";
    my $source = App::BatchRelease::Source::Git->new( root => $path );
    return { %entry, skip => 'not the top of a git checkout' } if !$source->is_checkout;

    my $fork = eval { $self->fork_reason($path) };
    return { %entry, skip => 'the check of its author on CPAN failed: ' . first_line($@) } if !defined $fork && $@;
    return { %entry, skip => $fork }                                                       if defined $fork;

    my $sync = eval { $self->sync($source) };
    return { %entry, skip => 'the check of its default branch against its upstream failed: ' . first_line($@) } if !$sync;
    return { %entry, skip => $sync->{skip} }                                                                    if defined $sync->{skip};
    $entry{pull} = $sync->{pull} if defined $sync->{pull};

    my $state = eval { App::BatchRelease::State::release_state( $source, $self->cpan ) };
    return { %entry, skip => 'the check of its state failed: ' . first_line($@) }    if !$state && $@;
    return { %entry, skip => 'its dist.ini is not committed on the default branch' } if !$state;
    %entry = ( %entry, %$state );
    my $reason = due($state);
    return { %entry, skip => $reason } if defined $reason;

    my $branch  = $source->default_branch;
    my $current = $sync->{switch} ? $branch : $source->current_branch // 'a detached head';
    return { %entry, skip => "the checkout is on $current, not on its default branch $branch" } if $current ne $branch;
    my @changes = $source->changes;
    return { %entry, skip => changed(@changes) . ', which dzil release refuses' } if @changes;

    if ( $self->conformant_only && defined( my $problem = conformance_problem($path) ) ) {
        return { %entry, skip => $problem };
    }
    return \%entry;
}


sub fork_reason ( $self, $path ) {
    my $name   = eval { Config::INI::Reader->read_file("$path/dist.ini")->{_}{name} } // return;
    my $author = $self->cpan->latest_author($name)                                    // return;
    return if List::Util::any { $_ eq $author } @{ $self->authors };
    return "the newest release of $name on CPAN is by $author, and --author does not name $author, so this checkout is a fork";
}


sub sync ( $self, $source ) {
    my $branch   = $source->default_branch;
    my $upstream = $source->upstream($branch) // return { skip => "its default branch $branch has no upstream, so nothing can tell whether it is behind; git branch --set-upstream-to gives it one" };
    my $fetched  = eval { $source->fetch( $upstream->{remote} ); 1 };
    return { skip => "git fetch $upstream->{remote} failed, so nothing can tell whether $branch is behind $upstream->{name}: " . first_line($@) } if !$fetched;
    my ( $ahead, $behind ) = $source->divergence( $branch, $upstream->{ref} );

    my $behind_by = plural( $behind, 'commit' ) . " behind $upstream->{name}";
    return { skip => $behind_by }                                                                                 if $behind && !$self->pull_latest;
    return {}                                                                                                     if !$self->pull_latest;
    return { skip => "$behind_by and " . plural( $ahead, 'commit' ) . ' ahead of it, so it cannot fast-forward' } if $behind && $ahead;

    my $switch = ( $source->current_branch // q{} ) ne $branch;
    my $pull   = join ' and ', ( $switch ? "check out $branch" : () ), ( $behind ? 'fast-forward ' . plural( $behind, 'commit' ) : () );
    return {} if $pull eq q{};
    my @changes = $source->changes;
    return { skip => changed(@changes) . ", so --pull-latest cannot $pull" } if @changes;

    if ( $self->dry_run ) {
        $source->tips->{$branch} = $upstream->{ref} if $behind;
        return { pull => $pull, switch => $switch };
    }
    my $pulled = eval {
        $source->switch($branch) if $switch;
        $source->pull            if $behind;
        1;
    };
    return { skip => "--pull-latest could not $pull: " . first_line($@) } if !$pulled;
    return {};
}


sub plural ( $count, $noun ) {
    return "$count $noun" . ( $count == 1 ? q{} : 's' );
}


sub changed (@changes) {
    return plural( scalar @changes, 'changed or untracked path' ) . ' in the work tree';
}


sub due ($state) {
    my $kind = $state->{state};
    return "released: CPAN has $state->{version}, and the default branch has nothing after its tag"                                         if $kind eq 'released';
    return 'CPAN has ' . ( $state->{version} // 'releases of it' ) . ', but no tag says which commit, so nothing can tell what is released' if $kind eq 'no_tag';
    return 'its dist.ini sets no version and does not load [Git::NextVersion], so nothing can tell what is released'                        if $kind eq 'no_version';
    if ( $kind eq 'unreleased_commits' && ( $state->{version_from} // q{} ) ne 'tag' ) {
        return plural( $state->{ahead_by}, 'commit' ) . " after the tag $state->{tag}, but dist.ini still says $state->{version}, which CPAN has: raise the version to release them";
    }
    return;
}


sub conformance_problem ($root) {
    my $results = eval { Dist::Conformance->new( root => $root )->check };
    return 'the conformance check could not run: ' . first_line($@) if !$results;
    my @failed = map { $_->{check} } grep { $_->{status} eq 'fail' } @$results;
    return 'not in full conformance: ' . join( ', ', @failed ) . ( @failed == 1 ? ' fails' : ' fail' ) if @failed;
    return;
}


sub first_line ($message) {
    return ( split m{\n}, $message // q{} )[0] // q{};
}


sub describe ($entry) {
    my $state = $entry->{state};
    return 'never released'                                                        if $state eq 'never_released';
    return "not uploaded, CPAN has $entry->{latest}"                               if $state eq 'not_uploaded';
    return plural( $entry->{ahead_by}, 'commit' ) . " after the tag $entry->{tag}" if $state eq 'unreleased_commits';
    return $state;
}


sub version_of ($entry) {
    return $entry->{version} // '?' if ( $entry->{version_from} // q{} ) ne 'tag';
    return 'first'                  if !defined $entry->{version};
    return "next after $entry->{version}";
}


sub listing ( $plan, $verb ) {
    my @release = @{ $plan->{release} };
    my @lines   = ( @release ? "$verb, in this order:" : 'Nothing to release.' );
    my $n       = 0;
    for my $entry (@release) {
        my @needs    = @{ $entry->{needs} // [] };
        my $untested = defined $entry->{untested} ? "; its release tests did not run: $entry->{untested}" : q{};
        push @lines, sprintf( '  %d. %s %s: %s%s%s%s', ++$n, $entry->{name}, version_of($entry), describe($entry), ( @needs ? '; after ' . join( ', ', @needs ) : q{} ), pull_note($entry), $untested ), "       $entry->{path}";
    }
    my @skipped = @{ $plan->{skipped} };
    push @lines, 'Skipped:' if @skipped;
    push @lines, map { my $entry = $_; '  ' . label($entry) . ": $entry->{skip}" . pull_note($entry) } @skipped;
    return join q{}, map { "$_\n" } @lines;
}


sub pull_note ($entry) {
    return defined $entry->{pull} ? "; would $entry->{pull} first" : q{};
}


sub label ($entry) {
    return defined $entry->{name} ? "$entry->{name} ($entry->{path})" : $entry->{path};
}


sub confirm ( $self, $plan ) {
    my @at;
    if ( $self->credentials->from_stdin ) {
        @at = App::BatchRelease::Prompt::at_terminal('the confirmation');
    }
    elsif ( !App::BatchRelease::Prompt::interactive() ) {
        die "Nobody can confirm the release: standard input is not a terminal.\nPass --yes to release without asking.\n";
    }
    my $count  = @{ $plan->{release} };
    my $answer = App::BatchRelease::Prompt::ask( 'Release these ' . plural( $count, 'distribution' ) . ' to CPAN? [y/N]', @at );
    return 0 if !$answer;
    my $typed = lc "$answer";
    $typed =~ s{\A\s+|\s+\z}{}g;
    return $YES{$typed} ? 1 : 0;
}


sub check_all ( $self, $plan ) {
    my %untested;
    for my $entry ( @{ $plan->{release} } ) {
        my ($pulled) = grep { $untested{$_} } @{ $entry->{needs} // [] };
        $untested{ $entry->{name} } = 'the pull comes first' if defined $entry->{pull};
        $untested{ $entry->{name} } //= "it requires $pulled, whose release tests did not run" if defined $pulled;
    }
    my @stdin  = $self->credentials->from_stdin ? ( stdin => App::BatchRelease::Prompt::answers_from() ) : ();
    my $walked = in_order(
        { release => [ grep { !$untested{ $_->{name} } } @{ $plan->{release} } ] },
        sub ( $entry, %options ) {
            print "\n== Testing $entry->{name} from $entry->{path}\n";
            return App::BatchRelease::Release::test( $entry->{path}, @stdin, %options );
        }
    );
    for my $built ( grep { defined } map { $_->{built} } @{ $walked->{done} } ) {
        Mojo::File->new($built)->remove_tree;
    }
    my %passed = map { $_->{name} => 1 } @{ $walked->{done} };
    my @release =
      map { defined $untested{ $_->{name} } ? { %$_, untested => $untested{ $_->{name} } } : $_ }
      grep { $passed{ $_->{name} } || defined $untested{ $_->{name} } } @{ $plan->{release} };
    my @failed = map { +{ %$_, skip => "its release tests failed: $_->{error}" } } @{ $walked->{failed} };
    return { release => \@release, skipped => [ @{ $plan->{skipped} }, @failed, @{ $walked->{held} } ] };
}


sub release_all ( $self, $plan ) {
    my @stdin  = $self->credentials->from_stdin ? ( stdin => App::BatchRelease::Prompt::answers_from() ) : ();
    my $walked = in_order(
        $plan,
        sub ( $entry, %options ) {
            print "\n== Releasing $entry->{name} from $entry->{path}\n";
            return App::BatchRelease::Release::release( $entry->{path}, $self->credentials, @stdin, %options );
        }
    );
    return { released => $walked->{done}, skipped => [ @{ $plan->{skipped} }, @{ $walked->{held} } ], failed => $walked->{failed} };
}


sub in_order ( $plan, $act ) {
    my ( %lib, %reason, @done, @failed, @held );
    for my $entry ( @{ $plan->{release} } ) {
        my ($blocked) = grep { !$lib{$_} } @{ $entry->{needs} // [] };
        if ( defined $blocked ) {
            push @held, { %$entry, skip => "requires $blocked, which $reason{$blocked}" };
            $reason{ $entry->{name} } = 'was skipped';
            next;
        }
        my @lib     = List::Util::uniq( map { @{ $lib{$_} } } @{ $entry->{needs} // [] } );
        my $outcome = $act->( $entry, @lib ? ( lib => \@lib ) : () );
        if ( defined $outcome->{error} ) {
            push @failed, { %$entry, error => $outcome->{error} };
            $reason{ $entry->{name} } = 'failed';
            next;
        }
        push @done, { %$entry, built => $outcome->{built} };
        $lib{ $entry->{name} } = [ ( defined $outcome->{built} ? "$outcome->{built}/lib" : () ), @lib ];
    }
    return { done => \@done, failed => \@failed, held => \@held };
}


sub summary ($outcome) {
    my ( $released, $skipped, $failed ) = @{$outcome}{qw{released skipped failed}};
    my @lines = ( q{}, 'Summary', sprintf( 'Released (%d):', scalar @$released ) );
    push @lines, map { my $entry = $_; "  $entry->{name} " . version_of($entry) } @$released;
    push @lines, sprintf( 'Skipped (%d):', scalar @$skipped );
    push @lines, map { my $entry = $_; '  ' . label($entry) . ": $entry->{skip}" } @$skipped;
    push @lines, sprintf( 'Failed (%d):', scalar @$failed );
    push @lines, map { my $entry = $_; '  ' . label($entry) . ": $entry->{error}" } @$failed;
    return join q{}, map { "$_\n" } @lines;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::BatchRelease - Release, in one run, every Dist::Zilla distribution of a set of checkouts whose work is not all on CPAN

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use 5.040;
    use App::BatchRelease;

    exit App::BatchRelease->new->run( qw{--author TESTER --dry-run}, '/bogus/Foo-Bar', '/bogus/Foo-Baz' );

=head1 DESCRIPTION

This is the program C<cpan-batch-release>.  Its POD says how a person uses it.
This page says what each part does, for a caller and for a test.

A run has five steps:

=over

=item 1. L</plan>

Fetches each checkout and looks at it, and sorts them into the ones to
release, in order, and the ones to skip, each with its reason.  It changes no
work tree, unless L</pull_latest> is set and this is not a dry run.

=item 2. L</check_all>

Runs the release tests of each distribution to release, in order, and skips
each one whose tests fail, and each one that requires it.  A dry run runs
them too.

=item 3. L</listing>

Prints both lists.  A dry run stops here.

=item 4. L</confirm>, then the credentials

Asks the person to confirm the list, then asks for the PAUSE username and
password, once, through L<App::BatchRelease::Credentials>.  Both happen
before the first release.

=item 5. L</release_all>

Releases each distribution of the list, in order, through
L<App::BatchRelease::Release>, skips each one that requires a distribution
whose release failed, and prints the summary.

=back

=head1 ATTRIBUTES

=head2 cpan

The client of MetaCPAN.  Default an L<App::BatchRelease::MetaCPAN>.

=head2 credentials

The L<App::BatchRelease::Credentials>.

=head2 dry_run

True to stop after the list.  Then nothing reads standard input, nothing
asks for credentials, and L</pull_latest> changes no checkout.  The fetch of
L</sync> and the release tests of L</check_all> still run.

=head2 conformant_only

True to skip each distribution that is not in full conformance, as
L</conformance_problem> says.

=head2 yes

True to release without asking for confirmation.

=head2 check_login

True, the default, to check the credentials with PAUSE before the first
build.  See L<App::BatchRelease::Credentials/check_with_pause>.

=head2 pull_latest

True to bring each checkout up to its upstream before the other checks: to
check out the default branch, and to fast-forward it with C<git pull
--ff-only>, as L</sync> says.  On a dry run, it only says what it would do.
Default false, and then a checkout whose default branch is behind its
upstream is skipped.

=head2 jobs

How many checkouts L</inspect_all> inspects at once.  Default 8.  1 inspects
them one after another, in this process.

=head2 authors

An array reference of the PAUSE IDs whose distributions this run releases,
in capitals.  L</inspect> skips a checkout whose newest release on CPAN
another author uploaded, because that checkout is a fork.  L</run> refuses
to start without one.  Default none, and then every distribution on CPAN is
somebody else's.

=head1 METHODS

=head2 run

C<(@arguments)>.  Runs the program with the arguments of the command line.

Returns an integer, the exit status: 0 when nothing failed, 1 when a release
failed, and 2 for a mistake in the arguments or a run that stopped before the
first release, such as an unanswered question or credentials that PAUSE
refused.

    exit App::BatchRelease->new->run(@ARGV);

=head2 plan

C<(@paths)>.  Looks at each path through L</inspect_all>, and orders the
distributions to release through L<App::BatchRelease::Prereqs/order>.

Returns a HashRef of C<release>, the entries to release, in order, and
C<skipped>, the entries to skip, in the order of the paths.

    my $plan = $app->plan( '/bogus/Foo-Bar', '/bogus/Foo-Baz' );
    say $_->{name} for @{ $plan->{release} };

An entry is
what L</inspect> returns, and an entry to release has C<needs> too, the
names of the distributions of the batch that it requires.  A distribution
whose requirements in the batch form a cycle is skipped, and so is one that
requires such a distribution, directly or through others.  So is one whose requirements cannot be read, and a
second checkout of a distribution that an earlier path already gave.

=head2 inspect_all

C<(@paths)>.

Returns a list of HashRef, what L</inspect> returns for each path, in the
order of the paths.

    my @entries = $app->inspect_all( '/bogus/Foo-Bar', '/bogus/Foo-Baz' );

An entry that is not skipped also has C<prereqs>, a hash
reference of C<provides> and C<requires>, as
L<App::BatchRelease::Prereqs/provides> and
L<App::BatchRelease::Prereqs/requires> return them for the path.  An entry
whose requirements cannot be read is skipped with the error.

Up to L</jobs> child processes inspect the paths at once, each path in one
of them, because the check of one path does not depend on another.  With one
job, or with one path, it inspects them in this process.  If L</inspect>
dies for a path, the entry of that path is skipped with the error.  If the
process that inspects a path ends before it returns an entry, the entry of
that path is skipped too.

=head2 inspect

C<($path)>.

Returns a HashRef, the entry for one path: C<path>, and, when it got that far,
C<name>, C<version> and the rest of what
L<App::BatchRelease::State/release_state> returns.  An entry to skip has
C<skip>, the reason.

    my $entry = $app->inspect('/bogus/Foo-Bar');
    say "$entry->{path}: $entry->{skip}" if defined $entry->{skip};

The path is skipped when:

=over

=item *

it is not a directory, has no F<dist.ini>, or is not the top of a git
checkout, so it is not clearly a Dist::Zilla distribution;

=item *

it is a fork, as L</fork_reason> says, or the check of that fails.  This
comes before the fetch, so a fork is neither fetched nor pulled;

=item *

L</sync> gives a reason: the fetch failed, the default branch has no
upstream, or it is behind its upstream and L</pull_latest> cannot bring it
up to date;

=item *

its F<dist.ini> is not committed on the default branch, or the check of its
state fails;

=item *

its state says that CPAN has its work, or that nothing can tell, or that
its version must be raised first: see L</due>;

=item *

it is due, but the checkout is not on its default branch, or has changes
that are not committed, because C<dzil release> releases the work tree;

=item *

it is due, L</conformant_only> is set, and L</conformance_problem> finds a
problem.

=back

On a dry run, an entry that a pull would change has C<pull>, what the pull
would do, such as C<check out main and fast-forward 2 commits>.  Then its
state is the one that it would have after the pull.

It changes nothing in the work tree of the checkout, unless
L</pull_latest> is set and this is not a dry run.  It fetches, as L</sync>
says.

=head2 fork_reason

C<($path)>.

Returns a string or undef.  The string says why the checkout C<$path> is a
fork: the newest release of its distribution on CPAN is by a PAUSE ID that
L</authors> does not name.  Undef when one of L</authors> uploaded that
release, or when the distribution has no release.

    my $reason = $app->fork_reason('/bogus/Foo-Bar');

It reads the name from the F<dist.ini> of the work tree, before
any fetch.  When that file does not parse or names no distribution, it gives
undef, and L<App::BatchRelease::State/release_state> reports the problem
later.  It dies when MetaCPAN fails.

=head2 sync

C<($source)>, an L<App::BatchRelease::Source::Git>.  Brings the checkout up to
date with its upstream, as far as it may, and says how it stands.

Returns a HashRef with C<skip>, the reason to skip the checkout, or else with
what a dry run would do, if anything: C<pull>, what L</inspect> says of it,
and C<switch>, true when it would check out the default branch.

    my $sync = $app->sync( App::BatchRelease::Source::Git->new( root => '/bogus/Foo-Bar' ) );

First it fetches the remote of the upstream of the default branch, on a dry
run too, because a fetch changes no branch and no work tree.  Then it counts
the commits of the default branch and of its upstream that the other does not
have.  The checkout is skipped:

=over

=item *

when the default branch has no upstream.  Then nothing can tell whether
somebody pushed work that it does not have, so it is skipped rather than
released on a guess.  C<git branch --set-upstream-to> gives it one.

=item *

when the fetch fails, because the counts would come from refs that may be
old.

=item *

without L</pull_latest>, when the default branch is behind its upstream,
because C<dzil release> would upload the old work tree, and
C<[Git::Push]> would refuse the push after the upload.  A branch that is
ahead is not skipped: C<[Git::Push]> pushes its commits.

=item *

with L</pull_latest>, when the default branch is behind and ahead at once,
so that it cannot fast-forward, or when the checkout must change branch or
fast-forward and has changes in the work tree.  It never stashes, merges,
rebases or resets.

=back

With L</pull_latest>, a checkout that is on another branch, or a detached
head, gets the default branch checked out, and a default branch that is
behind is fast-forwarded with C<git pull --ff-only>.  One that is up to date
is not pulled.  On a dry run, neither happens: C<pull> says what would, and
the L<App::BatchRelease::Source::Git/tips> of the source points the default
branch at its upstream, so that the state of the distribution is the one
that the fast-forward would give.

=head2 confirm

C<($plan)>.  Asks whether to release the distributions of the plan.  It asks
at F</dev/tty> when the credentials came on standard input.

Returns a boolean, true for C<y> or C<yes>, in any case.

    exit 0 if !$app->confirm($plan);

It dies when nobody can answer, and says to pass C<--yes>.

=head2 check_all

C<($plan)>, what L</plan> returns.  Runs the release tests of each
distribution to release, in order, through
L<App::BatchRelease::Release/test> and L</in_order>, before anything is
confirmed or released.  A distribution whose release tests fail is skipped,
and so is each one that requires it, directly or not.  That holds whether or
not its F<dist.ini> loads C<[TestRelease]>.

On a dry run, a distribution that a pull would change is not tested, because
its work tree is not yet the one that would be released, and neither is one
that requires it.  Such an entry stays in the list, with C<untested>, the
reason.

Each test run keeps its build under F<.build/> of the checkout, so that a
distribution that requires it gets its F<lib/>.  When all have run, this
removes the build of each one whose tests passed.  Dist::Zilla leaves the
build of one that failed, for a person to look at.

When the credentials came on standard input, each test run reads its own
questions from L<App::BatchRelease::Prompt/answers_from>, as in
L</release_all>.

Returns a HashRef, a plan as L</plan> returns it: C<release>, the entries
whose release tests passed or did not run, in order, and C<skipped>, those of
the plan, then each one whose release tests failed, then each one that
requires such a distribution, each with C<skip>.

    my $plan = $app->check_all( $app->plan( '/bogus/Foo-Bar', '/bogus/Foo-Baz' ) );

=head2 release_all

C<($plan)>.  Releases each distribution of the plan, in order, through
L<App::BatchRelease::Release/release> and L</in_order>.  A distribution that
requires one of the batch that was not released, because its release failed
or because it was skipped for that reason, is skipped.

When the credentials came on standard input, each release reads its own
questions from L<App::BatchRelease::Prompt/answers_from>, the terminal or,
without one, F</dev/null>.

Returns a HashRef of C<released>, C<skipped> and C<failed>, each a list of
entries.  The skipped ones are those of the plan and then those that this
skipped, each with C<skip>, and a failed one has C<error>.

    my $outcome = $app->release_all($plan);
    print summary($outcome);

=head1 FUNCTIONS

=head2 plural

C<($count, $noun)>.

Returns a string, the count and the noun, with an C<s> unless the count is 1.

    my $words = plural( 2, 'commit' );    # 2 commits

=head2 changed

C<(@changes)>, what L<App::BatchRelease::Source::Git/changes> returns.

Returns a string, how many paths of the work tree are changed or untracked,
in words.

    my $words = changed( $source->changes );    # 2 changed or untracked paths in the work tree

=head2 due

C<($state)>, what L<App::BatchRelease::State/release_state> returns.

Returns a string or undef: undef when the distribution is due for a release
that C<dzil release> can make, else the reason that it is not.

    my $reason = due($state);
    say "skipped: $reason" if defined $reason;

The reasons:

=over

=item *

C<never_released> and C<not_uploaded> are due.

=item *

C<unreleased_commits> is due when the version comes from the tags, as with
C<[Git::NextVersion]>, which gives the next release a new version.  With a
C<version> in F<dist.ini>, that version is on CPAN already, PAUSE refuses it
a second time, and C<[Git::Tag]> refuses to write its tag again, so it is not
due until somebody raises the version.

=item *

C<released>, C<no_tag> and C<no_version> are not due.

=back

=head2 conformance_problem

C<($root)>.

Returns a string or undef: undef when the checkout C<$root> is in full
conformance, as L<Dist::Conformance> defines it: L<Dist::Conformance/check>
reports no check as C<fail>, which is when C<conformance check> exits 0.  Else
the reason, which names each check that failed, or says why the check could
not run, for example when the checkout has no F<.conformance.yml>.

    my $problem = conformance_problem('/bogus/Foo-Bar');

It reads the
checkout, and changes nothing in it.  It fetches the standards of a git
source into the cache of L<Dist::Conformance::Source::Git>.

=head2 first_line

C<($message)>.

Returns a string, the first line of C<$message>, without its newline.

    my $line = first_line($@);

=head2 describe

C<($entry)>.

Returns a string, the state of an entry to release, in words.

    my $words = describe($entry);    # never released

=head2 version_of

C<($entry)>.

Returns a string, the version that the release of an entry will have, as far
as this program can tell: the version of F<dist.ini>, or the next after the
version of the last tag when the tags give it.

    my $version = version_of($entry);    # next after 0.004

=head2 listing

C<($plan, $verb)>, what L</plan> returns and the words that start the list.

    print listing( $plan, 'To release' );

Returns a string, the text of the plan: the distributions to release, in order, each with its
version, its state, the distributions of the batch that it requires and its
path, then the ones to skip, each with its reason.  An entry with C<pull>, from
a dry run, says what the pull would do first.  An entry with C<untested>, from
L</check_all>, says why its release tests did not run.

=head2 pull_note

C<($entry)>.

Returns a string, what the pull of a dry run would do for the entry, as words
to append to its line, such as C<; would check out main and fast-forward 2
commits first>.  Empty when the entry has no C<pull>.

    my $line = label($entry) . pull_note($entry);

=head2 label

C<($entry)>.

Returns a string, the name of the distribution of an entry and its path, or
only the path when it has no name.

    my $words = label($entry);    # Foo-Bar (/bogus/Foo-Bar)

=head2 in_order

C<($plan, $act)>.  Calls the code C<$act> with each entry to release of the
plan, in order, and the options for L<App::BatchRelease::Release>.  C<$act>
returns what L<App::BatchRelease::Release/release> returns.  An entry that
requires one of the batch whose C<$act> failed, or that was held for that
reason, is held, and C<$act> does not get it.

The tests of a distribution run against the modules that are installed, and a
distribution of the batch that was built a moment ago is not installed, nor
yet indexed by CPAN.  So C<$act> gets the option C<lib>, the F<lib/> of the
build of each distribution of the batch that the entry requires, directly or
not.  The build has the versions that C<[PkgVersion]> wrote.

Returns a HashRef of C<done>, the entries whose C<$act> succeeded, each with
C<built>, the directory of its build, C<failed>, the entries whose C<$act>
failed, each with C<error>, and C<held>, the entries that it held, each with
C<skip>.

    my $walked = in_order( $plan, sub ( $entry, %options ) { App::BatchRelease::Release::test( $entry->{path}, %options ) } );

=head2 summary

C<($outcome)>, what L</release_all> returns.

Returns a string, the text of the summary: the distributions that were
released, skipped, each with the reason, and failed, each with the error.

    print summary( $app->release_all($plan) );

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/App-BatchRelease/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 CONTRIBUTOR

=for stopwords troglodyne-robot

troglodyne-robot <trogbot@troglodyne.net>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC


Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
