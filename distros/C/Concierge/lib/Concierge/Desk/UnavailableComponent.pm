package Concierge::Desk::UnavailableComponent v0.15.2;
use v5.36;

our $VERSION = 'v0.15.2';

# ABSTRACT: Stand-in substituted for a failed optional Concierge desk component

use Concierge::Desk::Component;

our $AUTOLOAD;

sub new ($class, %args) {
    return bless {
        name             => $args{name},
        reason           => $args{reason},
        class            => $args{class},
        payload          => $args{payload},
        min_version      => $args{min_version},
        revalidate_after => $args{revalidate_after},
        last_attempt     => time(),
        _real            => undef,   # set once a revalidation attempt succeeds
    }, $class;
}

sub AUTOLOAD {
    my $self = shift;

    my $called = $AUTOLOAD;
    $called =~ s/.*:://;

    # Once healed via revalidation, delegate directly and permanently --
    # same precedent as DeferredComponent's own cache-after-first-success.
    return $self->{_real}->$called(@_) if $self->{_real};

    # 'revalidate_after' (and 'class', required to re-attempt at all) are
    # both optional -- absent for every stand-in built before this
    # feature existed, and for one constructed with no args at all (see
    # below). This check is a single defined-and-numeric-comparison, so a
    # repeatedly-called stand-in costs nothing extra until it's actually
    # due for a retry.
    if (defined $self->{revalidate_after} && $self->{class}
        && (time() - $self->{last_attempt}) >= $self->{revalidate_after}) {
        $self->{last_attempt} = time();
        my $result = Concierge::Desk::Component::build_component(
            $self->{class}, $self->{payload}, $self->{min_version},
        );
        if ($result->{success}) {
            $self->{_real} = $result->{component};
            return $self->{_real}->$called(@_);
        }
        $self->{reason} = $result->{message};
    }

    my $name   = $self->{name}   // '(unknown)';
    my $reason = $self->{reason} // '(unknown reason)';

    return {
        success => 0,
        message => "Component '$name' unavailable: $reason",
    };
}

# Explicit no-op DESTROY, so object teardown resolves directly to this
# method instead of falling through to AUTOLOAD for 'DESTROY' (Perl
# invokes AUTOLOAD for a missing DESTROY just like any other missing
# method). Since this sub exists, normal method resolution always finds
# it first -- untestable by design (object teardown timing isn't
# something a test can observe from outside), not a coverage gap.
sub DESTROY {
    # uncoverable subroutine
}

1;

__END__

=head1 NAME

Concierge::Desk::UnavailableComponent - Stand-in substituted for a failed optional Concierge desk component

=head1 VERSION

v0.15.2

=head1 SYNOPSIS

    my $comp = Concierge::Desk::UnavailableComponent->new(
        name   => 'some_component',
        reason => $@,
    );

    my $result = $comp->add_record('acme', {});
    # { success => 0, message => "Component 'some_component' unavailable: ..." }

    # With lazy revalidation: a later call, at least 30 seconds after the
    # last attempt, re-tries construction before giving up again.
    my $comp2 = Concierge::Desk::UnavailableComponent->new(
        name             => 'some_component',
        reason           => $@,
        class            => 'Some::Component',
        payload          => $payload,
        revalidate_after => 30,
    );

=head1 DESCRIPTION

C<Concierge::Desk::UnavailableComponent> is substituted by
L<Concierge/open_desk> in place of an C<optional> component whose
C<new()> died at desk-open time. It accepts any method call and returns
a uniform failure hashref, so application code that always checks
C<< $result->{success} >> continues to work without special-casing a
missing component.

This substitution can only happen at C<open_desk()> time, and only for
a component that was configured C<< optional => 1 >> in the desk's
C<components> block at build time. It presupposes the component
already succeeded once: a C<setup()> failure always fails the entire
desk build, regardless of C<optional> (see
L<Concierge::Desk::Setup/build_desk>), so the desk could not have been
built -- and Concierge could not have been instantiated -- unless this
component's C<setup()> succeeded. C<UnavailableComponent> stands in
only for a later C<new()> failure, typically in some subsequent process
opening the same already-built desk, where something in that runtime
environment (a missing library, an unreachable resource) causes
construction to fail even though the persisted C<payload> itself is
fine.

By default (C<class> and C<revalidate_after> both absent, as at every
call site that predates this feature), this substitution is permanent
for the life of the process, same as always. If both are supplied, a
later method call -- any method call, not a dedicated check -- that
lands at least C<revalidate_after> seconds after the last attempt
triggers one lazy re-attempt via
L<Concierge::Desk::Component/build_component> first. A successful
re-attempt heals this stand-in permanently: the real object is cached
internally and every call, including the one that triggered the heal,
delegates to it from then on -- the same cache-after-success precedent
L<Concierge::Desk::DeferredComponent> already follows. A failed
re-attempt just updates C<reason> and resets the clock; there is still
no proactive notification when either happens (see
L<Concierge::Desk::Component/FORWARD REFERENCE: AVAILABILITY-CHANGE
CALLBACKS>). See L<Concierge/Additional Components> for the
C<revalidate_after> config option that supplies these constructor
arguments.

Outside of that lazy, on-access path, there is no other supported way to
swap in a working component after this substitution occurs. Desk
configuration is fixed at C<open_desk()> time, and patching
C<< $concierge->{name} >> directly with a live replacement, while
technically possible today, is not a sanctioned pattern.

=head1 METHODS

=head2 new

    my $comp = Concierge::Desk::UnavailableComponent->new(
        name   => $component_name,
        reason => $failure_reason,

        # Optional -- omit all of these to get the original, permanent
        # (never-retried) behavior:
        class            => $component_class,
        payload          => $payload,
        min_version      => $min_version,
        revalidate_after => $seconds,
    );

Constructor. Stores C<name> (the component's key in the desk's
C<components> config) and C<reason> (typically the C<$@> captured from
the failed C<new()> call) on the blessed object, plus whatever is needed
for a later lazy revalidation attempt (C<class>, C<payload>,
C<min_version>, C<revalidate_after>) if that feature is in use.
C<last_attempt> is recorded as the construction time, representing the
failed attempt that produced this stand-in.

=head2 AUTOLOAD

Any method call other than C<DESTROY> is caught by C<AUTOLOAD>. Once
healed via revalidation, it delegates directly to the cached real
object. Otherwise, if C<revalidate_after> has elapsed since the last
attempt, it re-attempts construction first (see L</DESCRIPTION> above).
Failing both of those, or if revalidation isn't configured at all, it
returns:

    { success => 0, message => "Component '$name' unavailable: $reason" }

regardless of arguments.

=head2 DESTROY

Explicit no-op, so object teardown does not fall through to C<AUTOLOAD>.

=head1 THE can()/isa() CAVEAT

C<AUTOLOAD> intercepts calls to methods that don't otherwise exist, but
it does B<not> make C<can()> or C<isa()> report true for those methods.
This class deliberately does B<not> override C<can()> or C<isa()> to
paper over that gap. Code that probes a component before calling it --

    if ($comp->can('add_record')) {
        $comp->add_record(...);
    }

-- will find C<can('add_record')> false on an C<UnavailableComponent>
stand-in, and so will silently skip the call instead of getting the
uniform failure hashref. The correct pattern, per
L<Concierge::Desk::Component/UNAVAILABLE COMPONENT SUBSTITUTION>, is to
call the method directly and check C<< $result->{success} >>, never to
probe with C<can>/C<isa> first. This caveat holds even after a
successful C<revalidate_after> heal -- the blessed object is still this
class, delegating internally, not the real component's own class.

=head1 SEE ALSO

L<Concierge::Desk::Component> -- the contract this class stands in for
when a component fails to load, and C<build_component()>, the shared
helper used for both the original failed attempt's category of check and
any later C<revalidate_after> re-attempt.

L<Concierge::Desk::DeferredComponent> -- the stand-in this class is
modeled on for lazy, cache-after-success behavior, in the opposite
direction (builds on first use rather than retrying after a failure).

L<Concierge> -- see C<open_desk()> for where this substitution happens,
and L<Concierge/Additional Components> for the C<revalidate_after> and
C<min_version> config options.

=head1 AUTHOR

Bruce Van Allen <bva@cruzio.com>

=head1 LICENSE

This module is free software; you can redistribute it and/or modify it
under the terms of the Artistic License 2.0.

=cut
