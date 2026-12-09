use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use FindBin;
use Cwd qw(getcwd);

use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Local::NativeCommand qw(run_shell_command);

use Developer::Dashboard::JSON qw(json_decode);

# The product half of the build 655 finding (third sighting: builds
# 371 and 647 before it). On the Windows x64 leg, d2 stop -o json was
# recorded with exit 255 and its JSON never reached the test's parser
# intact: the merged output the parser was handed began with the
# folder-locking warning. That warning is ruled product behaviour -
# PathRegistry _apply_dir_mode_degrading (R566) degrades a failed
# Windows ACL lock to a warn, on stderr, so one un-lockable folder
# does not kill the command - and stderr warnings are legitimate for
# a CLI. The product contract this file pins is the other half: in
# JSON mode the command exits truthfully and stdout carries exactly
# one parseable JSON document, whatever stderr carries. The streams
# are kept apart by construction here: run_shell_command returns
# them separately and only stdout is handed to the parser. The
# harness half of the finding (t/05's _run merging the streams
# before its 51 json_decode call sites) is pinned in t/05 itself.
#
# On a POSIX leg the ACL degrade never fires (a chmod failure there
# dies by the same ruling), so locally this file is a fence: it
# passes today and guards the contract. Its teeth are on the
# Windows legs, where the degrade condition lives.

my $repo      = getcwd();
my $perl      = $^X;
my $lib       = File::Spec->catdir( $repo, 'lib' );
my $dashboard = File::Spec->catfile( $repo, 'bin', 'd2' );

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;

my ( $init_out, $init_err, $init_exit ) = run_shell_command(
    "cd '$home' && '$perl' -I'$lib' '$dashboard' init",
    { timeout => 120 },
);
is( $init_exit, 0, 'the contract home initialises' ) or diag $init_err;

my ( $stop_out, $stop_err, $stop_exit ) = run_shell_command(
    "cd '$home' && '$perl' -I'$lib' '$dashboard' stop -o json",
    { timeout => 120 },
);
is( $stop_exit, 0, 'd2 stop -o json exits 0 on a healthy home' )
  or diag "stderr was: $stop_err";

my $stop_doc = eval { json_decode($stop_out) };
ok( $stop_doc && ref $stop_doc eq 'HASH',
    'd2 stop -o json stdout parses as one JSON document with the streams kept apart' )
  or diag 'parse died: ' . $@ . 'stdout was: ' . $stop_out;
is( $stop_doc && $stop_doc->{action}, 'stop',
    'the parsed stdout document is the stop payload' );

done_testing();

__END__

=head1 NAME

t/1027-d2-json-stream-contract.t - the product half of the JSON stream separation pins (build 655 finding)

=head1 PURPOSE

Pin the product contract for JSON mode: the command exits
truthfully and stdout carries exactly one parseable JSON
document, with the streams kept apart, whatever stderr carries.

=head1 WHY IT EXISTS

Build 655 stopped at a d2 stop -o json assertion on the Windows
x64 leg with exit 255 recorded and the test's JSON parser handed
a merged string beginning with the folder-locking warning. The
warning itself is ruled behaviour (the R566 degrade, a warn on
stderr); what must hold regardless is the JSON contract on
stdout and a truthful exit.

=head1 WHEN TO USE

Run it on the pin branch for the product half's state, and again
on the joined branch after any fix, where every assertion must
pass on all five legs.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1027-d2-json-stream-contract.t

=head1 WHAT USES IT

The build 655 fix line: Faye's two pins (this product pin and the
harness pin in t/05), the remedies they govern, then the five-leg
Jenkins proof before any item 52 re-fire.

=head1 EXAMPLES

The stop run is made in a freshly initialised home with nothing
running: the payload is the stop document with an empty collector
list, and the parser is handed stdout alone.

=head1 EXPECTED STATE

On master fb48ede4 this file passes on a POSIX leg - the product
contract holds where the ACL degrade cannot fire, so the file is
a fence locally. On a Windows leg under the degrade condition it
convicts any product-side breach of the contract (a non-truthful
exit, or stdout that is not one JSON document). The red pin of
the pair is the harness pin in t/05, which fails on every leg.

=cut
