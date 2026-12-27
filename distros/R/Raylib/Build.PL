use v5.40;
use Dist::Build;

use Data::Dumper;
print Dumper(\@ARGV);

my @args;
for ( my $i = 0; $i < @ARGV; $i++ ) {
    if    ( $ARGV[$i] eq '--make' )     { $i++ }
    elsif ( $ARGV[$i] =~ /\A-+make=/ )  { next }
    else                                { push @args, $ARGV[$i] }
}

local %ENV = %ENV;
$ENV{PERL_MB_OPT} =~ s/--make(?:=\S+|\s+\S+)//g if defined $ENV{PERL_MB_OPT};

Build_PL( \@args, \%ENV );
