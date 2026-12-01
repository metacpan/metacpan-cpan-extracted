use v5.36;

package Ekorn::Pipeline::Workers::Worker;

use IO::Socket::INET ();
use Storable         ();
use Ekorn::Pipeline;
use Ekorn::Pipeline::Gather        ();
use Ekorn::Pipeline::Source        ();
use Ekorn::Pipeline::Workers::Wire qw(
    write_frame read_frame resolve unplaced
    token_variable);

our $VERSION = 'v0.1.2';


# A worker: a new perl, run as
#
#   perl -I... -e 'require Ekorn::Pipeline::Workers::Worker; Ekorn::Pipeline::Workers::Worker::run()' PORT
#
# with its token in its environment, never on its command line, which
# every user of the computer can read (D16). It takes the token out of
# %ENV, so the block, and what it starts, never sees it.
#
# It connects to the parent, says who it is, takes its setup, loads the
# functions it names, runs init, and says it's ready; then takes a
# value, runs the block on it, and replies, until the parent closes its
# socket; then done.
#
# The block runs inside a run of its own, made for each value, so that
# Ekorn itself gives it the parent's context, through a source, and
# ending, by calling it from a flush when the parent was ending. The
# result's number and original are set by hand, in the one variable of
# Ekorn's that isn't lexical. A stop or an error is caught around the
# block, before the inner run sees it, and sent back as it was, an
# error object too, if it can be frozen (D13). A stop crosses as its
# values, which the stage throws again as an Ekorn::Pipeline::Stop; one
# that isn't an array carries none, as in Ekorn (D18).
sub run () {
    my($port)  = @ARGV;
    my $token  = delete $ENV{token_variable()} // '';
    my $socket = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port,
        Proto    => 'tcp',
    ) or die "A worker of Ekorn::Pipeline::Workers couldn't connect: $!\n";
    binmode $socket;
    write_frame($socket, Storable::nfreeze([$token, $$])) or exit 2;
    my $frame = read_frame($socket) // exit 0;
    my $setup = Storable::thaw($frame);
    my(@state, $block, $done);
    my $ready = eval {
        $block = resolve($setup->{block}) // die "there's no $setup->{block}\n";
        $done  = $setup->{done}
            && (resolve($setup->{done}) // die "there's no $setup->{done}\n");
        if ($setup->{init}) {
            my $init = resolve($setup->{init}) // die "there's no $setup->{init}\n";
            @state = $init->(@{ $setup->{init_args} });
        }
        1;
    };
    write_frame($socket, Storable::nfreeze($ready ? [1] : [0, "$@"])) or exit 2;
    exit 0 unless $ready;
    my($value, $where, $kind, $payload);
    my $call = sub () {
        my @results = eval {
            local $Ekorn::Pipeline::CURRENT_RESULT
                = defined $where->{number}
                ? [$where->{number} - 1, $where->{original}]
                : undef;
            local $_ = $value;
            $block->($value, @state);
        };
        if (my $error = $@) {
            ($kind, $payload)
                = ref $error && $error isa 'Ekorn::Pipeline::Stop'
                ? (stop => eval { [@{ $error }[1 .. $#$error]] } // [])
                : (err => _crossing($error));
            return;
        }
        ($kind, $payload) = (ok => \@results);
        return;
    };
    my $stage = Ekorn::Pipeline::Gather->new(sub {
        return (
            sub { $where->{ending} ? ()        : $call->() },
            sub { $where->{ending} ? $call->() : () },
        );
    });
    my $source = Ekorn::Pipeline::Source->new(sub {
        my $given = 0;
        return {step => sub { $given++ ? () : 1 }, context => $where->{context}};
    });
    my $run = Ekorn::Pipeline->new($stage);
    while (defined(my $job = read_frame($socket))) {
        (my $seq, $value, $where) = @{ Storable::thaw($job) };
        ($kind, $payload)
            = (err => "$setup->{stage} ran nothing for $setup->{what} #$seq\n");
        $run->iterator($source)->all;
        my $reply
            = eval { Storable::nfreeze([$seq, $kind, $payload]) }
            // Storable::nfreeze([
                $seq,
                err =>
                "$setup->{stage} can't send back the results of $setup->{what} #$seq: "
                . unplaced($@) . "\n",
            ]);
        write_frame($socket, $reply) or last;
    }
    $done->(@state) if $done;
    STDOUT->flush;
    STDERR->flush;
    exit 0;
}


# An error as it was, an object included, so the program can catch it
# as it would a plain stage's (Ekorn-Pipeline's 2026-0065, D13); one
# that can't be frozen, such as an object holding a handle, crosses as
# its message, ending in a newline, so the stage adds no line of its
# own.
sub _crossing ($error) {
    return $error if !ref $error || eval { Storable::nfreeze([$error]); 1 };
    my $message = "$error";
    return $message =~ m( \n \z )x ? $message : "$message\n";
}

1;

__END__

=encoding utf8

=head1 NAME

Ekorn::Pipeline::Workers::Worker - a worker of Ekorn::Pipeline::Workers' pool

=head1 DESCRIPTION

What runs in each worker of L<Ekorn::Pipeline::Workers>' pool, a fresh
perl the pool starts: C<run> connects back to the program, is set up,
and runs the named function for each value it's sent. Nothing here is
for callers, and it may change in any release.

=head1 FUNCTIONS

=head2 run

What a worker runs, as the pool starts it, given the port on its
command line, and its token in its environment.

=head1 AUTHOR

Iain Campbell E<lt>cpanic@cpan.orgE<gt>

=head1 LICENSE

Copyright (c) 2026 by Iain Campbell.

This is free software; you can redistribute it and/or modify it under the
same terms as the Perl 5 programming language system itself.

=cut
