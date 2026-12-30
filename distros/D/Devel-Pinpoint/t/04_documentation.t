=pod

The documentation shows what really is printed.

=cut

use v5.38;
use Test2::V0;

use lib 't/lib';
use Program;

my $documentation = read_file('lib/Devel/Pinpoint.pm') =~ s/^    //gmr;
my ($program, $printed) = $documentation =~ /^% cat app\.pl\n(.*?)\n% perl -MDevel::Pinpoint app\.pl\n(.*?)\n=/ms;
is warnings_of($program), $printed =~ s/app\.pl/program.pl/r . "Hello Kay, your plan is .\n", 'the synopsis';
is scalar(() = warnings_of(read_file('eg/order.pl')) =~ /^ +\| +\^+ /gm), 3, 'the example';

# Each example of a message runs as a program of its own, with its code on the line that it tells
my $SETUP = <<'END' =~ s/\n\s*/ /gr;
use v5.38;
package Shop::Date { }
my $user = { name => 'Kay', color => '#ff0000', title => "\x{4F1A}\x{9577}", email => '' };
my $order = { price => 1200, count => '3 pieces', people => 0, change => -4, items => ['tea'], date => bless({}, 'Shop::Date') };
my ($width, $start) = (2, 5);
open STDOUT, '>', '/dev/null';
END
my @messages = map { s/\n+\z/\n/r } grep { / at app\.pl line \d+\.\n/ } split /^(?=\S)/m, $documentation =~ s/.*^=head1 MESSAGES//msr;
for my $message (@messages) {
    my ($line, $code) = $message =~ /^ +(\d+) \| (.*)/m;
    my $printed = warnings_of($SETUP . "\n" x ($line - 1) . "$code\n") =~ s/^It has failed.*\n//gmr;
    is $printed, $message =~ s/ at \Kapp\.pl/program.pl/r, $code;
}
is scalar(@messages), 25, 'all of them were found';

sub read_file ($path) {
    open my $in, '<:raw', $path or die "$path: $!";
    local $/;
    return scalar <$in>;
}

done_testing;
