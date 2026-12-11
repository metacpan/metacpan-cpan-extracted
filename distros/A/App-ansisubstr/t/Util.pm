use v5.24;
use warnings;

use Data::Dumper;
use lib '.';
use t::Runner;

use Text::ParseWords qw(shellwords);

$ENV{PERL5LIB} = join ':', @INC;

sub ansisubstr {
    my @opts = @_;
    Runner->new(
	sub {
	    use App::ansisubstr;
	    exit App::ansisubstr->new->run(@opts);
	});
}

sub test {
    my %arg = @_;
    (my $runner = ansisubstr shellwords($arg{option}))
	->setstdin($arg{stdin})->run;
    is($runner->{stdout}, $arg{expect}, "option: $arg{option}");
}

1;
