package API::Docker::Type::ContainerSummary::Health;
# ABSTRACT: Summary of health status
our $VERSION = '0.007';
use API::Docker::Type;
use namespace::clean;


docker status => Str,
  since => '1.55', enum => [qw( none starting healthy unhealthy )];


docker failing_streak => Int, since => '1.55';


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

API::Docker::Type::ContainerSummary::Health - Summary of health status

=head1 VERSION

version 0.007

=head1 DESCRIPTION

Generated from the inline C<Health> schema of the C<ContainerSummary>
definition in C<spec/v1.55.yaml>.

Added in v1.52, before that version all container summary not include
Health. After this attribute introduced, it includes containers with no
health checks configured, or containers that are not running with none.

=head2 status

The health status of the container. The swagger enumerates C<none>,
C<starting>, C<healthy> and C<unhealthy>.

=head2 failing_streak

FailingStreak is the number of consecutive failures.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-api-docker/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
