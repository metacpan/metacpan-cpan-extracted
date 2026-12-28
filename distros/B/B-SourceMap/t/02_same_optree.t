use v5.38;
use Test2::V0;
use lib 't/lib';
use Compiled qw(write_module);
use B ();

# Perl has to compile the code to the same ops, whether anybody listens or not

my $code = do { local $/; <DATA> };

sub shape ($op) {
    return () if !$$op;
    my @shape = join ',', $op->name, $op->flags, $op->private, $op->targ;
    if ($op->flags & B::OPf_KIDS) {
        for (my $kid = $op->first; $$kid; $kid = $kid->sibling) {
            push @shape, '(', shape($kid), ')'
        }
    }
    return @shape;
}

sub shapes ($package) {
    no strict 'refs';
    return { map { $_ => join ' ', shape(B::svref_2object(\&{"${package}::$_"})->ROOT) } grep { defined &{"${package}::$_"} } sort keys %{"${package}::"} };
}

# First without: the hooks stay, asleep, after the first recording
my $plain = write_module("package Plain;\n$code");
require $plain;
my $recorded  = write_module("package Recorded;\n$code");
my $operators = B::SourceMap->record($recorded, sub { require $recorded });

is scalar(keys shapes('Plain')->%*), 5;
is shapes('Recorded'), shapes('Plain');
cmp_ok scalar(@$operators), '>', 5, 'and it did listen';

is Recorded::words('a b  c'), Plain::words('a b  c'), 'split / / is not split " "';

done_testing;

__DATA__
use strict;
sub words { return scalar(my @words = split(/ /, $_[0])) }
sub element { my ($data, $key) = @_; return $data->{$key}[0]{name} // $data->{other} }
sub exist { my %known = @_; return exists $known{a}{b} && delete $known{a} }
sub text { my ($name) = @_; return "<$name>" . $name . "\n" }
sub loop { my $sum = 0; for my $n (@_) { next if $n < 0; $sum += $n * 2 } while (my $n = shift) { $sum-- } return $sum }
