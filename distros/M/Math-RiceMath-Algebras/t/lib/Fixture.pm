package Fixture;
use 5.020;
use strict;
use warnings;
use Carp           qw(croak);
use Exporter       qw(import);
use File::Basename qw(dirname);
use File::Spec;
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(read_table rows_of num within_bound close_to eps);
my @DIR = ( dirname(__FILE__), '..', 'fixtures' );

sub read_table {
    my ($name) = @_;
    my $path
        = File::Spec->file_name_is_absolute($name) ? $name : File::Spec->catfile( @DIR, $name );
    open my $handle, '<', $path or croak "Cannot read $path: $!";
    my @lines = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    my ( @columns, @rows );
    for my $line (@lines) {
        chomp $line;
        next if $line =~ /\A\#/xms;
        my @fields = split /\t/xms, $line, -1;
        if ( !@columns ) {
            @columns = @fields;
            next;
        }
        my %row;
        @row{@columns} = @fields;
        push @rows, \%row;
    }
    return \@rows;
}

sub rows_of {
    my ( $rows, $function ) = @_;
    return [ grep { $_->{function} eq $function } @{$rows} ];
}

sub num {
    my ($field) = @_;
    return                    if $field eq q{-};
    return 9**9**9            if $field =~ /\A\+?inf\z/xms;
    return -9**9**9           if $field =~ /\A-inf\z/xms;
    return 9**9**9 / 9**9**9  if $field eq 'nan';
    croak "bad number $field" if $field !~ /\A[-+]?[0-9.]+(?:[eE][-+]?[0-9]+)?\z/xms;
    return 0 + $field;
}

sub within_bound {
    my ( $err, $bound ) = @_;
    return $err <= $bound ? 1 : 0;
}
sub eps { my ($kind) = @_; return $kind eq 'f32' ? 2**-23 : 2**-52 }

# |a - b| <= k * eps * max(1, |b|), as in tests/common/mod.rs.
sub close_to {
    my ( $x, $y, $k, $kind ) = @_;
    my $mag = abs $y;
    return within_bound( abs( $x - $y ), $k * eps($kind) * ( $mag > 1 ? $mag : 1 ) );
}
1;
__END__

=head1 NAME

Fixture - fixture reader and Rust tolerance checks

=head1 DESCRIPTION

C<read_table> returns rows as hash refs; C<rows_of> filters by function.
C<num> parses numbers or a dash. C<within_bound>, C<close_to> and C<eps>
implement the tolerance checks of F<tests/common/mod.rs>.

=cut
