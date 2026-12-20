package Command;

use v5.26;
use warnings;
use utf8;
use Command::Run;

$ENV{PERL5LIB} = join ':', @INC;

sub new {
    my $class = shift;
    bless { command => [ $^X, qw(-Ilib), @_ ] }, $class;
}

sub exec {
    my $obj = shift;
    my $stdin = shift;
    my $result = Command::Run->new(
	command => $obj->{command},
	defined $stdin ? (stdin => $stdin) : (),
    )->run->{data};
    $result =~ s/ +$//mg;
    $result;
}

1;
