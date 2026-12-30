package App::SSH::Group;
use 5.008;
use strict;
use warnings;

our $VERSION = '0.03';

1;

__END__

=head1 NAME

App::SSH::Group - Run commands across persistent SSH sessions

=head1 SYNOPSIS

    ssh-group web01 web02
    ssh-group -i hosts.txt
    ssh-group --report results.jsonl

=head1 DESCRIPTION

This distribution installs L<ssh-group>. The module provides a version
number only. Run the command on a Unix host with OpenSSH. Each target
needs a POSIX shell, hostname and whoami. Verify host keys and configure
non-interactive authentication before connecting.

Check the target list with C<:hosts>. Each shell command goes to all
connected hosts. Start with C<pwd> and exit with C<:quit>. A failed
command pauses input. Check the host states before using C<:resume>.
After a disconnect or timeout, remote commands may still be running.

Live sessions are limited to 64 hosts. For larger inventories use
C<--report> to inspect saved results offline. See C<ssh-group --help>
and L<https://github.com/kawamurashingo/ssh-group> for details.

=head1 AUTHOR

SHINGO

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 SHINGO.

This is free software. You may redistribute it and/or modify it under
the same terms as Perl 5 itself (Artistic License 1.0 or GNU GPL
version 1 or later).

=cut
