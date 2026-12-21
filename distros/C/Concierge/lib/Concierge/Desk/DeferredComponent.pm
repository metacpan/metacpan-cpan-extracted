package Concierge::Desk::DeferredComponent v0.15.2;
use v5.36;

our $VERSION = 'v0.15.2';

# ABSTRACT: Stand-in that defers a 'defer' component's real construction until first use

use Concierge::Desk::Component;

our $AUTOLOAD;

sub new ($class, %args) {
    return bless {
        name             => $args{name},
        class            => $args{class},
        payload          => $args{payload},
        min_version      => $args{min_version},
        revalidate_after => $args{revalidate_after},
        _real            => undef,   # built on first use, cached here once successful
    }, $class;
}

sub AUTOLOAD {
    my $self = shift;

    my $called = $AUTOLOAD;
    $called =~ s/.*:://;

    unless ($self->{_real}) {
        my $result = Concierge::Desk::Component::build_component(
            $self->{class}, $self->{payload}, $self->{min_version},
        );
        if ($result->{success}) {
            $self->{_real} = $result->{component};
        } else {
            # Not permanent, though it looks it at first glance: if
            # 'revalidate_after' was configured, the UnavailableComponent
            # built here carries it through, so a later call may still
            # lazily heal (see Concierge::Desk::UnavailableComponent).
            # Without it, this is permanent for this instance -- matches
            # the original precedent exactly; no retry, ever.
            require Concierge::Desk::UnavailableComponent;
            $self->{_real} = Concierge::Desk::UnavailableComponent->new(
                name => $self->{name}, reason => $result->{message},
                class => $self->{class}, payload => $self->{payload},
                min_version => $self->{min_version},
                revalidate_after => $self->{revalidate_after},
            );
        }
    }

    return $self->{_real}->$called(@_);
}

# Explicit no-op DESTROY, so object teardown resolves directly to this
# method instead of falling through to AUTOLOAD for 'DESTROY' (Perl
# invokes AUTOLOAD for a missing DESTROY just like any other missing
# method) -- critically, without this, object teardown at the end of
# every test/request would itself trigger the deferred build. Since this
# sub exists, normal method resolution always finds it first --
# untestable by design (object teardown timing isn't something a test
# can observe from outside), not a coverage gap.
sub DESTROY {
    # uncoverable subroutine
}

1;

__END__

=head1 NAME

Concierge::Desk::DeferredComponent - Stand-in that defers a 'defer' component's real construction until first use

=head1 VERSION

v0.15.2

=head1 SYNOPSIS

    my $comp = Concierge::Desk::DeferredComponent->new(
        name    => 'reports',
        class   => 'Concierge::Reports',
        payload => $payload,
    );

    # Nothing has been built yet. The first real method call triggers
    # Concierge::Reports->new($payload) and caches the result:
    my $result = $comp->get_signal_report('x');

    # Subsequent calls delegate directly to the cached real object --
    # no second construction attempt:
    my $result2 = $comp->get_signal_report('y');

=head1 DESCRIPTION

C<Concierge::Desk::DeferredComponent> is installed by L<Concierge/open_desk>
in place of a component marked C<< defer => 1 >> in the desk's
C<components> config block, once that component has passed its open-time
C<probe()> check (see L<Concierge::Desk::Component/probe_component>). It
defers the component's real, potentially expensive C<new($payload)> call
until the first actual method call, then caches the resulting object (or,
on failure, an L<Concierge::Desk::UnavailableComponent> stand-in) and
delegates every call -- including that first one -- to it from then on.

Modeled directly on C<Concierge::Desk::UnavailableComponent>: same
C<AUTOLOAD>-based shape, opposite direction. C<UnavailableComponent>
permanently fails every call from the start; C<DeferredComponent> builds
the real thing on first use and then behaves exactly as if that real
object had been installed at C<open_desk()> time all along.

There is no self-replacement of C<< $concierge->{$name} >> -- the proxy
stays in place permanently and caches+delegates internally. This keeps
the mechanism simple; the overhead of one extra method-forwarding call is
negligible next to what a real component's methods typically do.

If the deferred build fails on first use, the resulting
C<UnavailableComponent> stand-in is, by default, permanent for the life
of this instance -- no retry is ever attempted, matching
C<UnavailableComponent>'s own default precedent exactly. If
C<revalidate_after> was supplied to this object's own constructor, it
(along with C<class>/C<payload>/C<min_version>) is passed straight
through to that internal stand-in, so a later call may still lazily heal
-- see L<Concierge::Desk::UnavailableComponent> for that mechanism. A
fresh process (a new C<open_desk()> call) re-attempts probing and
deferred construction from scratch regardless.

=head1 METHODS

=head2 new

    my $comp = Concierge::Desk::DeferredComponent->new(
        name    => $component_name,
        class   => $component_class,
        payload => $payload,

        # Optional -- forwarded to the internal UnavailableComponent
        # stand-in if the first-use build fails:
        min_version      => $min_version,
        revalidate_after => $seconds,
    );

Constructor. Stores C<name> (the component's key in the desk's
C<components> config), C<class> (the component's real class name), and
C<payload> (exactly what will be passed to the real class's C<new()> on
first use) on the blessed object, plus C<min_version>/C<revalidate_after>
if supplied (forwarded to the internal C<UnavailableComponent> stand-in
on failure -- see below). Does not build or C<require> the real class --
that happens lazily, in C<AUTOLOAD>, on first method call.

=head2 AUTOLOAD

Any method call other than C<DESTROY> is caught by C<AUTOLOAD>. On the
first such call, it builds the component via
L<Concierge::Desk::Component/build_component> (C<require>s C<class>,
checks C<min_version> if given, then calls C<< $class->new($payload) >>):

=over 4

=item * On success, the resulting object is cached and the original call
is delegated to it.

=item * On failure, a L<Concierge::Desk::UnavailableComponent> stand-in
is built and cached instead (never a live crash), carrying through
C<min_version>/C<revalidate_after> if this object had them, and the
original call is delegated to I<that> -- returning the standard
C<< { success => 0, message => "Component '$name' unavailable: ..." } >>
failure hashref.

=back

Every subsequent call delegates directly to the cached object -- the
real component is never constructed more than once by I<this> object.
A failed first attempt is, by default, never retried by this object
either; if the cached stand-in has C<revalidate_after>, I<it> may still
lazily heal on a later call, per its own documented behavior.

=head2 DESTROY

Explicit no-op, so object teardown does not fall through to C<AUTOLOAD>
and inadvertently trigger the deferred build.

=head1 THE can()/isa() CAVEAT

Exactly as documented for L<Concierge::Desk::UnavailableComponent>:
C<AUTOLOAD> intercepts calls to methods that don't otherwise exist, but
it does B<not> make C<can()> or C<isa()> report true for those methods,
whether or not the real component has been built yet. Code that probes a
component with C<can()>/C<isa()> before calling it will find the probe
false on a C<DeferredComponent> stand-in, even before any deferred build
has occurred. The correct pattern, per
L<Concierge::Desk::Component/UNAVAILABLE COMPONENT SUBSTITUTION>, is to
call the method directly and check C<< $result->{success} >>, never to
probe with C<can>/C<isa> first.

=head1 SEE ALSO

L<Concierge::Desk::Component> -- the contract this class defers;
C<probe_component()>, the shared helper used to revalidate a C<defer>
component before installing this stand-in; and C<build_component()>, the
shared helper this class uses for its own first-use build.

L<Concierge::Desk::UnavailableComponent> -- the stand-in this class
delegates to internally if the deferred build itself fails, including
for any further C<revalidate_after> lazy healing from that point on.

L<Concierge> -- see C<open_desk()> for where this substitution happens,
and L<Concierge/Additional Components> for the C<revalidate_after> and
C<min_version> config options.

=head1 AUTHOR

Bruce Van Allen <bva@cruzio.com>

=head1 LICENSE

This module is free software; you can redistribute it and/or modify it
under the terms of the Artistic License 2.0.

=cut
