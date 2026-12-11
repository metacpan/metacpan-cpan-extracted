use v5.24;
use warnings;

use Data::Dumper;
use lib '.';
use t::Runner;

use Text::ParseWords qw(shellwords);

$ENV{PERL5LIB} = join ':', @INC;

sub ansised {
    my @opts = @_;
    Runner->new(
	sub {
	    use App::ansised;
	    exit App::ansised->new->run(@opts);
	});
}

sub test {
    my %arg = @_;
    (my $runner = ansised shellwords($arg{option}))
	->setstdin($arg{stdin})->run;
    is($runner->{stdout}, $arg{expect}, "option: $arg{option}");
}

1;
