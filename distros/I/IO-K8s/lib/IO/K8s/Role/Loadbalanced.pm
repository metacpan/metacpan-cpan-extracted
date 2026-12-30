package IO::K8s::Role::Loadbalanced;
# ABSTRACT: Role for traffic distribution (weighted backends, mirroring)
our $VERSION = '1.114';
use Moo::Role;

# The fluent setters below build the spec through IO::K8s::Role::SpecBuilder
# rather than by hand, so that role is a hard dependency of this one (k103).
# IO::K8s::Role::APIObject composes SpecBuilder for every top-level Kind, so
# these are satisfied for anything built with IO::K8s::APIObject; a class
# that composes this role without them now fails at composition time,
# naming the missing method, instead of at the first setter call.
requires qw( spec_array spec_get spec_push spec_set );


sub set_weighted {
    my ($self, $name, $weight) = @_;
    my $services = $self->spec_array('weighted.services');
    for my $i (0 .. $#$services) {
        next unless ($self->spec_get("weighted.services.$i.name") // '') eq $name;
        $self->spec_set("weighted.services.$i.weight", $weight);
        return $self;
    }
    $self->spec_push('weighted.services', { name => $name, weight => $weight });
    return $self;
}


sub mirror_to {
    my ($self, $name, %opts) = @_;
    $self->spec_push('mirroring.mirrors', {
        name => $name,
        $opts{percent} ? (percent => $opts{percent}) : (),
    });
    return $self;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Role::Loadbalanced - Role for traffic distribution (weighted backends, mirroring)

=head1 VERSION

version 1.114

=head1 SYNOPSIS

    use IO::K8s;

    my $k8s = IO::K8s->new(with => ['IO::K8s::Traefik']);

    # weighted round-robin between two Kubernetes Services
    my $split = $k8s->new_object('TraefikService',
        metadata => { name => 'api-split', namespace => 'default' },
    );
    $split->set_weighted('canary', 10)->set_weighted('stable', 90);

    # mirror one percent of the traffic to a shadow Service
    my $mirror = $k8s->new_object('TraefikService',
        metadata => { name => 'api-mirror', namespace => 'default' },
    );
    $mirror->spec_set('mirroring.name', 'stable');
    $mirror->mirror_to('shadow', percent => 1);

=head1 DESCRIPTION

This role provides the two traffic-distribution operations documented in
the README's fluent-API section: weighted backend fan-out and traffic
mirroring. Both write through L<IO::K8s::Role::SpecBuilder>'s C<spec_*>
methods, so the role composes cleanly with CRD classes whose C<spec> is
either a hash or a typed object.

The only bundled class that composes this role is
L<IO::K8s::Traefik::V1alpha1::TraefikService>, whose spec
(L<IO::K8s::Traefik::V1alpha1::TraefikServiceSpec>) declares C<weighted>
and C<mirroring>. A custom CRD class can compose it too, provided its
C<spec> exposes the same C<weighted.services> / C<mirroring.mirrors> shape
on the wire; the role does nothing useful for a spec without it.

=head2 set_weighted

    $obj->set_weighted($name, $weight);

Upserts a weighted backend into C<spec.weighted.services>. If a backend with
C<< name => $name >> already exists its weight is replaced; otherwise the
C<< { name => $name, weight => $weight } >> entry is appended. The
shape is that of the C<weighted> block of a Traefik C<TraefikService>
(L<IO::K8s::Traefik::V1alpha1::WeightedRoundRobin>). Returns C<$self> for
chaining.

    $route->set_weighted('api-v1', 90)->set_weighted('api-v2', 10);

=head2 mirror_to

    $obj->mirror_to($name, percent => $percent);

Appends a mirror entry under C<spec.mirroring.mirrors> that sends a
percentage of traffic (C<percent>, 1-100) to the named backend. C<percent>
is optional -- when omitted the entry has no C<percent> field and the
consumer decides the default. Mirroring entries are appended; the method
does not de-duplicate. Returns C<$self> for chaining.

    $route->mirror_to('shadow', percent => 5);

=head1 SEE ALSO

L<IO::K8s::Traefik>, L<IO::K8s::Role::Routable>, L<IO::K8s::Role::SpecBuilder>,
L<IO::K8s::APIObject>

=cut

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/pplu/io-k8s-p5/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHORS

=over 4

=item *

Torsten Raudssus <getty@cpan.org>

=item *

Jose Luis Martinez Torres <jlmartin@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2018-2026 by Jose Luis Martinez Torres <jlmartin@cpan.org>.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

L<https://raudssus.de/>

=cut
