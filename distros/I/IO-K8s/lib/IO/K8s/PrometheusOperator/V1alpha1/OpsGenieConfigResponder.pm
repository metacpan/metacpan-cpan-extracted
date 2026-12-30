package IO::K8s::PrometheusOperator::V1alpha1::OpsGenieConfigResponder;
# ABSTRACT: OpsGenieConfigResponder defines a responder to an incident.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s id       => Str;
k8s name     => Str;
k8s type     => Str, { required => 'schema', enum => [qw(team teams user escalation schedule)] };
k8s username => Str;





1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::OpsGenieConfigResponder - OpsGenieConfigResponder defines a responder to an incident.

=head1 VERSION

version 1.114

=head2 id

id defines the unique identifier of the responder.
This corresponds to the responder's ID within OpsGenie.

=head2 name

name defines the display name of the responder.
This is used when the responder is identified by name rather than ID.

=head2 type

type defines the type of responder.
Valid values include "user", "team", "schedule", and "escalation".
This determines how OpsGenie interprets the other identifier fields.

=head2 username

username defines the username of the responder.
This is typically used for user-type responders when identifying by username.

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
