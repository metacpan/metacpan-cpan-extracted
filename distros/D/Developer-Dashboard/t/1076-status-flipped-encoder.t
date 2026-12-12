# t/1076-status-flipped-encoder.t
#
# Item 91, the second isolation's pins. The first isolation
# found the value: the canonical house boolean itself, correctly
# normalized at the boundary. The second isolation found the
# channel: once the WebSocket companion's first go routine has
# run, the GoRoutine engine's cloned interpreters flip the
# process, and this process's JSON::XS can no longer encode the
# house boolean class at all - even though is_bool still holds
# for it, so the encoder's locating walk finds no culprit and
# rethrows the bare backend text. In-process stacks that never
# start a go routine never flip, which is the whole
# live-versus-harness difference in the original report.
#
# The settled fix shape these pins assert: the house encoder's
# failure path gains one step. When the locating walk finds no
# unencodable value, the encode is retried once with every
# boolean-class value in the structure converted to the
# encoder's native boolean class; success returns the retry's
# output, failure rethrows as today. The happy path is
# untouched, and the located contract for genuinely unsupported
# objects is untouched - a culprit is found before any retry.
#
# The flip is process-wide, so this file runs its unflipped
# controls first, then flips its own process, proves the flip
# with a witness (the raw backend encoder now refuses the
# house boolean directly), and only then asserts the contract
# in the flipped state. If a stack does not flip, the witness
# fails and the file is red: the pins refuse to pass vacuously
# on a stack that cannot exercise the shape. Since item 93,
# the flip is made by the bystander route: the engine's repair
# restores the encoder's registration in whichever interpreter
# spawns, so a plain go routine no longer flips its spawner -
# a routine's nested spawn flips this interpreter, which has
# not itself spawned since.
#
# HOW TO USE: prove -Ilib t/1076-status-flipped-encoder.t

use strict;
use warnings;

use FindBin qw($Bin);
use File::Spec;
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

use lib File::Spec->catdir( $Bin, 'lib' );

use Developer::Dashboard::GoRoutine qw(go wait_all channel);
use Developer::Dashboard::JSON qw(json_encode json_decode);
use JSON::XS ();

plan tests => 8;

my $house_bool = json_decode('{"flag":true}')->{flag};
my $bool_payload = { flag => $house_bool };
my $clean_payload = {
    array  => [ { prog => 'demo', alias => 'D', status => 'ok' } ],
    hash   => { demo => { prog => 'demo', alias => 'D', status => 'ok' } },
    status => {},
};

# Unflipped controls.
my $clean_before = eval { json_encode($clean_payload) };
ok( defined $clean_before, 'control: a clean payload encodes before the flip' );
my $bool_before = eval { json_encode($bool_payload) };
ok( defined $bool_before && $bool_before =~ /"flag"\s*:\s*true/,
    'control: a house boolean encodes as JSON true before the flip' );

# The flip, by the bystander route (item 93 re-pin): a routine
# that itself spawns a nested routine leaves THIS interpreter
# flipped, because this interpreter has not itself spawned
# since that nested spawn.
channel( slot => 'item91inner', 1 );
channel( slot => 'item91flip', 1 );
go sub {
    go sub { channel( send => 'item91inner', 'inner-ran' ); };
    my $inner = channel( receive => 'item91inner' );
    channel( send => 'item91flip', $inner );
};
my $flip_note = channel( receive => 'item91flip' );
wait_all();

# The witness: the raw backend encoder now refuses the house
# boolean directly. Without this, the pins below could pass on
# a stack that never flipped and prove nothing.
my $raw = JSON::XS->new->utf8->canonical->pretty;
my $witness = eval { $raw->encode($bool_payload); 1 };
ok( !$witness, 'witness: flipped by a nested spawn it did not make, the raw encoder refuses the house boolean' );

# (1) In the flipped process, a payload carrying a house
# boolean encodes successfully through the house encoder, its
# JSON type preserved as true.
my $flipped_json = eval { json_encode($bool_payload) };
ok( defined $flipped_json,
    '(1) a house boolean payload encodes through json_encode in the flipped process' );
ok( defined $flipped_json && $flipped_json =~ /"flag"\s*:\s*true/,
    '(1) the field is rendered as JSON true, not a string or a number' );

# (2) In the same flipped process, a payload carrying a
# non-boolean blessed object still dies with the located error.
my $secret = 'XYZZY-NEVER-PRINT';
my $non_bool = bless \$secret, 'Item91FlippedNonBool';
my $bad_json = eval { json_encode( { flag => $non_bool } ) };
my $bad_error = $@;
ok( !defined $bad_json && $bad_error =~ /flag/ && $bad_error =~ /Item91FlippedNonBool/,
    '(2) a non-boolean blessed object still fails with the located error in the flipped process' );
ok( $bad_error && $bad_error !~ /neither allow_blessed/ && $bad_error !~ /XYZZY-NEVER-PRINT/,
    '(2) the located error is not the bare backend text and prints no value' );

# (3) The happy path is untouched by the flip: a clean payload
# encodes byte-identically to its unflipped encoding.
my $clean_after = eval { json_encode($clean_payload) };
ok( defined $clean_after && defined $clean_before && $clean_after eq $clean_before,
    '(3) a clean payload encodes byte-identically in the flipped process' );

package Item91FlippedNonBool;

# A blessed object with no boolean behaviour and no
# stringification: nothing about it is encodable, in either
# process state.

1;

__END__

=head1 NAME

t/1076-status-flipped-encoder.t - pins for the house encoder in a process flipped by the GoRoutine engine

=head1 PURPOSE

Pins the settled contract for encoding after the process has been flipped by a go routine, the state the live server runs in: a payload carrying a house boolean encodes successfully with its JSON type preserved; a payload carrying a non-boolean blessed object still fails with the located error naming the field path and the class; clean payloads encode byte-identically. A witness assertion proves the process really flipped, so the file cannot pass vacuously on a stack where the flip does not occur.

=head1 WHY IT EXISTS

The item 91 live failure survived the boundary normalization because the dying value was the canonical house boolean itself: after the WebSocket companion's first go routine, the engine's cloned interpreters leave the process unable to encode that class through the raw backend, while is_bool still holds, so the encoder's locating walk found no culprit and rethrew the bare text. These pins hold the encoder's retry step that closes that case, and the witness keeps them honest.

=head1 WHEN TO USE

Run it when changing Developer::Dashboard::JSON's encode failure path, the boolean normalization, or the GoRoutine engine's interpreter handling.

=head1 HOW TO USE

prove -Ilib t/1076-status-flipped-encoder.t - the file flips its own process through a routine's nested spawn after its unflipped controls, so it must not share a process with other test files' unflipped assumptions beyond what prove already separates by file.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. It uses Developer::Dashboard::JSON and Developer::Dashboard::GoRoutine.

=head1 EXAMPLES

prove -Ilib t/1076-status-flipped-encoder.t

=head1 EXPECTED STATE

On the code before the retry step, assertions 4 and 5 fail with the bare backend error while the controls, the witness and the located-error assertions pass. Once the retry step is in, all eight assertions pass.

=cut
