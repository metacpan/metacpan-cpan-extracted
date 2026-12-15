package Fixture;
use strict;
use warnings;
use Exporter 'import';
use Carp           qw(croak);
use POSIX          ();
use File::Basename qw(dirname);
use File::Spec;
my $spec_path
    = File::Spec->catfile( dirname(__FILE__), File::Spec->updir, 'fixtures', 'core-spec.md' );
open my $spec_fh, '<', $spec_path or croak "cannot open $spec_path: $!";
my ($core_tolerance) = do { local $/ = undef; <$spec_fh> }
    =~ /relative \s+ tolerance \s+ (\S+)/x;
close $spec_fh;
our @EXPORT_OK = qw(rows number close_enough);

sub number { my ($v) = @_; return defined($v) && $v ne '-' ? 0 + $v : undef }

sub rows {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!";
    my @lines = <$fh>;
    close $fh;
    my ( @columns, @out );
    for my $line (@lines) {
        next if $line =~ /\A\#/x;
        chomp $line;
        my @fields = split /\t/x, $line, -1;
        if ( !@columns ) { @columns = @fields; next }
        my %row;
        @row{@columns} = map { /\A(?:nan|[+-]?inf|-)\z/ix ? number($_) : $_ } @fields;
        push @out, \%row;
    }
    return \@out;
}

sub close_enough {
    my ( $actual, $expected, $scale, $tolerance ) = @_;
    $expected = number($expected);
    return POSIX::isnan($actual) if POSIX::isnan($expected);
    return $actual == $expected  if !POSIX::isfinite($expected);
    $scale //= abs($expected) > 1 ? abs($expected) : 1;

    $tolerance //= $core_tolerance;
    return abs( $actual - $expected ) <= $tolerance * $scale;
}
1;

=for comment Tabular oracle parsing and Rust-tolerance comparisons.
