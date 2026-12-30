# ABSTRACT: The exit code of a command run through Rex, on every connection type

package Rex::Rancher::ExitStatus;
our $VERSION = '0.005';
use v5.14.4;
use warnings;

# Rex leaves the plain exit code in $? (Rex 1.16.1: Interface/Exec/Local.pm
# and OpenSSH.pm shift it themselves, Helper/SSH2.pm sets exit_status), only
# Rex::LibSSH leaves it shifted by 8. A plain exit code is at most 255, a
# shifted non-zero one at least 256. Not covered: Rex sets $? = 300 when
# run(..., timeout => N) times out, which is read here as 1. lib/ does not
# use that option.
sub exit_code {
  my ( $status ) = @_;
  return $status > 255 ? $status >> 8 : $status;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Rex::Rancher::ExitStatus - The exit code of a command run through Rex, on every connection type

=head1 VERSION

version 0.005

=head1 DESCRIPTION

Internal to L<Rex::Rancher>.

=head2 exit_code($status)

  my $out  = Rex::Commands::Run::run($cmd, auto_die => 0);
  my $exit = Rex::Rancher::ExitStatus::exit_code($?);

The exit code in C<$status>, which is C<$?> as Rex's C<run> left it: the
plain code (local, OpenSSH and Net::SSH2 connections) or the code shifted by
8 (L<Rex::LibSSH>). Only for C<$?> after Rex's C<run>: after Perl's own
C<system> or C<close> it is C<$? E<gt>E<gt> 8>.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/rex-rancher/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
