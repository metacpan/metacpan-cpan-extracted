use strict;
use warnings;
use Test::More;
use File::Find;

eval "use Test::Perl::Critic; use Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter";
plan skip_all => 'Test::Perl::Critic and Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter '
    . 'required for testing unused variables in scripts' if $@;

# The scripts: files in bin and script with a Perl shebang line
my @scripts;
find({ no_chdir => 1, wanted => sub {
    return if !-f $_;
    open my $fh, '<', $_ or die "Can't read $_: $!";
    my $first_line = <$fh> // '';
    push(@scripts, $_) if $first_line =~ /\A#!\s*(?:\S*\/env\s+)?\S*perl/;
} }, grep { -d } qw(bin script));
plan skip_all => 'No scripts found' if !@scripts;

# The empty profile keeps the distribution's own Perl::Critic settings out of this check
Test::Perl::Critic->import(
    '-profile'       => '',
    '-single-policy' => 'Variables::ProhibitUnusedVarsStricter',
);
plan tests => scalar @scripts;
critic_ok($_) for sort @scripts;
