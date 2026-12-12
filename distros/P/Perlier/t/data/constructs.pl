use v5.38;
no strict;
use feature qw(try defer class);
no warnings;
foreach my $k (sort keys %h) { next if !$k; last }
for (my $i = 0; $i < 10; $i++) { $s += $i }
while (my $line = <$fh>) { chomp $line }
until ($done) { $done = 1 }
print for @l;
do { $x++ } while $x < 5;
LINE: while (1) { last LINE }
my @s = sort { $a <=> $b } @n;
my $r = \&foo;
my @x = @{ $ref }{qw(a b)};
my %y = %$h{qw(a b)};
my $c = $#{ $aref };
local $_ = shift;
my ($first, @rest) = @_;
our $VERSION = '1.0';
$x = -e $file ? 1 : 0;
$y = !!$z;
$z = - -1;
$w = $a ** -$b;
$v = $s =~ s/a/b/r;
@a = (1) x 3;
$str = "a" . "b" x 2;
print STDERR "x\n";
print {$fh} "y\n";
printf STDOUT "%s\n", $x;
open(my $fh, '<', $file) or die "can't: $!";
my $ok = eval { foo(); 1 } or do { warn $@ };
sub r { return unless defined wantarray }
my %h = map { $_ => 1 } grep { defined } @list;
$obj->method->{key}[0]->other(1);
$class->SUPER::new(%args);
__PACKAGE__->meta;
my $s = sprintf('%d', 3);
goto &$code;
&$code;
&{$code}(1);
wantarray ? @r : $r[0];
my $re = qr/x/;
@$aref = ();
$$sref = 1;
${ $sref } = 2;
$h->@*;
$h->%*;
$#$aref;
if (not $x and $y or not $z) { 1 }
unless ($x) { 1 } else { 2 }
sub f :prototype($) ($x, $y = 5, @rest) { ... }
sub g :lvalue { $main::x }
my $m = &$code(1) + &{$code};
my %kv = %h{qw(a b)};
my @files = <*.c>;
local $x = 1;
undef $y;
require Foo::Bar;
require 5.006;
goto LABEL;
next LINE if $x;
BEGIN { $x = 1 }
END { $x = 2 }
package Foo::Bar;
package Baz { my $q = 1 }
try { die 1 } catch ($e) { warn $e } finally { 1 }
{ defer { cleanup() } }
my ($a, $b) = (1, 2);
my $nf = not $x;
format STDOUT =
@<<< @>>>
$a, $b
.
print -foo, Foo::Bar->new, Foo::Bar::baz(1);
my sub inner { 1 }
class Bar { }
class Foo :isa(Bar) { field $x :param = 1; method m ($y) { $y } }
LINE: for my $x (@l) { next LINE }
