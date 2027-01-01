package Atomic::Pipe::XS;
use strict;
use warnings;

our $VERSION = '0.006';

# Atomic::Pipe only uses this backend when the numbers match. Bump it when the
# methods or object fields the two share change.
our $ABI_VERSION = 3;

require XSLoader;
XSLoader::load('Atomic::Pipe::XS', $VERSION);

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Atomic::Pipe::XS - Optional XS backend for Atomic::Pipe.

=head1 DESCRIPTION

This distribution makes L<Atomic::Pipe> several times faster at reading and
writing small messages. When it is installed, Atomic::Pipe loads it and uses C
versions of its busiest methods: C<write_message()>, C<write_burst()>,
C<fill_buffer()>, C<read_message()>, and C<get_line_burst_or_data()>. Nothing
about the API or the bytes on the pipe changes.

L<Atomic::Pipe/"XS ENHANCEMENTS"> lists the cases where Atomic::Pipe uses its
pure-Perl code instead. C<< read_message(debug => 1) >> always uses the pure-Perl code, and so does output that waits in the queue of a
non-blocking writer.

=head1 SYNOPSIS

There is nothing to call. Install it and L<Atomic::Pipe> uses it.

    use Atomic::Pipe;
    print Atomic::Pipe->BACKEND, "\n";    # XS

=head1 BENCHMARKS

L<Atomic::Pipe/"XS ENHANCEMENTS"> compares the speed of the pure-Perl code and
the XS code. Messages of a few hundred bytes gain the most, because the
pure-Perl cost per message is mostly fixed overhead. Large messages are limited
by copying and by the pipe itself.

=head1 SOURCE

The source code repository for Atomic-Pipe can be found at
L<https://github.com/exodist/Atomic-Pipe>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
