use v5.36;

package Ekorn::Pipeline::Workers::Wire;

# What the program and its workers share: messages framed by length on
# a socket, and functions found by name. For Ekorn::Pipeline::Workers'
# own modules, not its callers.

use Exporter qw(import);

our $VERSION   = 'v0.1.0';
our @EXPORT_OK = qw(write_frame read_frame resolve unplaced token_variable);


# The environment variable that gives a worker its token: its
# environment, not its command line, which every user of the computer
# can read (Ekorn-Pipeline's 2026-0065, D16).
sub token_variable () {
    return 'EKORN_PIPELINE_WORKERS_TOKEN';
}


# A message without the places Perl added to it: Storable's own file
# and line, and the pool's, say nothing a caller can act on.
sub unplaced ($message) {
    return $message =~ s( (?: ,?\ at\ \S+\ line\ \d+ )+ \.? \n? \z )()xsr;
}


# The code a name gives, loading its module if it must; undef if none.
# A module that won't load dies with Perl's reason, less its place, so
# a caller learns why, not only that there's no function.
sub resolve ($name) {
    my($module) = $name =~ m( \A (.+) :: \w+ \z )x;
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict)
    unless (defined &{ $name }) {
        (my $file = "$module.pm") =~ s( :: )(/)gx;
        eval { require $file; 1 } or die unplaced($@) . "\n";
    }
    return defined &{ $name } ? \&{ $name } : undef;
}


# Write a frame: its length, then it. False if the socket's gone.
sub write_frame ($fh, $frame) {
    my $data = pack('N', length $frame) . $frame;
    while (length $data) {
        my $wrote = syswrite $fh, $data;
        return 0 unless $wrote;
        substr $data, 0, $wrote, '';
    }
    return 1;
}


sub _read_exactly ($fh, $length) {
    my $data = '';
    while (length $data < $length) {
        my $read = sysread $fh, $data, $length - length $data, length $data;
        return undef unless $read;    ## no critic (Subroutines::ProhibitExplicitReturnUndef)
    }
    return $data;
}


sub read_frame ($fh) {
    my $header = _read_exactly($fh, 4) // return undef;    ## no critic (Subroutines::ProhibitExplicitReturnUndef)
    return _read_exactly($fh, unpack 'N', $header);
}

1;

__END__

=encoding utf8

=head1 NAME

Ekorn::Pipeline::Workers::Wire - what Ekorn::Pipeline::Workers' program and workers share

=head1 DESCRIPTION

For L<Ekorn::Pipeline::Workers>' own modules: C<write_frame> and
C<read_frame> send and take a message framed by its length on a socket,
and C<resolve> gives the code a C<'Module::function'> name names,
loading its module if it must. Nothing here is for callers, and it may
change in any release.

=head1 FUNCTIONS

=head2 write_frame

    write_frame($socket, $frame)

Writes the frame's length, then the frame. False if the socket's gone.

=head2 read_frame

    my $frame = read_frame($socket);

The next frame, or undef once the socket's closed.

=head2 resolve

    my $code = resolve('Module::function');

The code the name names, loading its module if it must; undef if
there's none. If the module won't load, it dies with Perl's reason.

=head2 token_variable

    $ENV{ token_variable() } = $token;

The name of the environment variable that gives a worker its token.

=head2 unplaced

    my $message = unplaced($@);

The message without the files and lines Perl put at its end, such as
Storable's own, and without its newline.

=head1 AUTHOR

Iain Campbell E<lt>cpanic@cpan.orgE<gt>

=head1 LICENSE

Copyright (c) 2026 by Iain Campbell.

This is free software; you can redistribute it and/or modify it under the
same terms as the Perl 5 programming language system itself.

=cut
