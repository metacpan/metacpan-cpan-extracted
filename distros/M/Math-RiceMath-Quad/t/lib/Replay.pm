package Replay;
use strict;
use warnings;
use Carp qw(croak);
use Math::RiceMath::Quad;
use Math::RiceMath::Quad::FFI;
use FFI::Platypus::Buffer qw(scalar_to_buffer);

# Argument descriptors give integer positions explicitly; f is a catalog index.
my %arguments = (
    adaptive_simpson => 'f r r o',
    exp_sinh         => 'f r r o',
    gauss_legendre   => 'f r r i',
    gauss_kronrod    => 'f r r i',
    qag              => 'f r r i o i',
    qags             => 'f r r o i',
    qagi             => 'f r r o i',
    qagp             => 'f r r a o i',
    romberg          => 'f r r o',
    sinh_sinh        => 'f o',
    tanh_sinh        => 'f r r o',
    trapezoid        => 'a r',
    trapezoid_x      => 'a a',
    simpson          => 'a r',
);
my %skip = map { $_ => 1 } qw(epsilon_limit epsilon_limit_f32);

sub number {
    my ( $text, $small ) = @_;
    return unpack $small ? 'f<' : 'd<', pack $small ? 'L<' : 'Q<', unpack $small ? 'L>' : 'Q>',
        pack 'H*', $text;
}

sub bits {
    my ( $value, $small ) = @_;
    my $word = unpack $small ? 'L<' : 'Q<', pack $small ? 'f<' : 'd<', $value;
    return sprintf $small ? '%08x' : '%016x', $word;
}

sub numbers {
    my ( $text, $small ) = @_;
    return [] if $text eq '-';
    return [ map { number( $_, $small ) } split /,/msx, $text ];
}

sub call_row {
    my ( $small, $name, $text ) = @_;
    my @types = split /\s+/msx, $arguments{$name} // croak "Unknown function $name";
    my @raw   = split /\|/msx,  $text;
    croak "Argument count for $name" if @raw != @types;
    my ( @args, $context );
    for my $type (@types) {
        my $v = shift @raw;
        if ( $type eq 'f' ) {
            $context = pack 'L', $v;
            my ($ptr) = scalar_to_buffer($context);
            my $real = $small ? 'float' : 'double';
            my $eval
                = Math::RiceMath::Quad::FFI::library()
                ->function( 'rm_quad_catalog_f' . ( $small ? '_f32' : q{} ),
                [ $real, 'opaque' ], $real );
            $v = sub { return $eval->call( $_[0], $ptr ); };
        }
        if ( $type eq 'r' ) { $v = number( $v, $small ); }
        if ( $type eq 'a' ) { $v = numbers( $v, $small ); }
        if ( $type eq 'o' ) {
            my ( $ea, $er, $max ) = split /,/msx, $v;
            $v = {
                epsabs          => number( $ea, $small ),
                epsrel          => number( $er, $small ),
                max_evaluations => 0 + $max
            };
        }
        $v = 0 + $v if $type eq 'i';
        push @args, $v;
    }
    my $fn = Math::RiceMath::Quad->can( $name . ( $small ? '_f32' : q{} ) );
    return $fn->(@args);
}

sub actual {
    my ( $small, $name, $args ) = @_;
    my $result;
    my $ok = eval { $result = call_row( $small, $name, $args ); 1 };
    if ( !$ok ) {
        my $e = $@;
        croak "$e" if !ref($e) || !$e->isa('Math::RiceMath::Quad::Error');
        my @detail
            = map { defined $e->$_ ? bits( $e->$_, 0 ) : '-' } qw(expected_value found_value);
        my @integers = map { defined $e->$_ ? $e->$_ : '-' } qw(expected found index);
        return [ $e->status, '-', $e->field, $e->reason, @detail, @integers ];
    }
    my @fields
        = $name eq 'gauss_kronrod'
        ? qw(result abserr resabs resasc evaluations)
        : qw(value abserr evaluations steps status);
    my @values
        = ref($result)
        ? map { /evaluations|steps|status/msx ? $result->{$_} : bits( $result->{$_}, $small ) }
        @fields
        : bits( $result, $small );
    return [ 0, join( ',', @values ), q{}, q{}, ('-') x 5 ];
}

sub run {
    my ($file) = @_;
    open my $in, '<', $file or croak "Cannot read RICEMATH_QUAD_RESULTS ($file): $!";
    my @lines = <$in>;
    close $in or croak "Cannot close $file: $!";
    my $report = { count => 0, failures => 0, differences => [] };
    my %seen;
    for my $line (@lines) {
        chomp $line;
        croak 'Data after END' if defined $report->{end};
        my ( $tag, @fields ) = split /\t/msx, $line, -1;
        next if $tag eq 'P';
        if ( $tag eq 'END' ) {
            croak 'Invalid END' if @fields != 1 || $fields[0] !~ /\A\d+\z/msx;
            $report->{end} = 0 + $fields[0];
            next;
        }
        croak "Expected R line, found $tag" if $tag ne 'R' || @fields != 12;
        my ( $precision, $name, $args, @want ) = @fields;
        croak "Unknown precision $precision" if $precision !~ /\Af(?:32|64)\z/msx;
        my $small = $precision eq 'f32';
        my $got   = actual( $small, $name, $args );
        $seen{ $name . ( $small ? '_f32' : q{} ) }++;
        $report->{count}++;

        if ( join( "\t", @{$got} ) ne join( "\t", @want ) ) {
            $report->{failures}++;
            push @{ $report->{differences} },
                  "$precision $name row $report->{count}: "
                . join( '|', @{$got} ) . ' != '
                . join( '|', @want )
                if @{ $report->{differences} } < 10;
        }
    }
    croak 'Missing END' if !defined $report->{end};
    $report->{missing} = [ grep { !$skip{$_} && !$seen{$_} } @Math::RiceMath::Quad::EXPORT_OK ];
    return $report;
}
1;
__END__
=head1 NAME

Replay - Compare public Perl calls with direct Rust fixture results

The optional R protocol uses IEEE bit strings for reals, comma-separated arrays
and options, and pipe-separated arguments. Integer positions come from the table.
Catalog callbacks share only the integrand with the reference, not the integrator.
The END count covers all R rows. Epsilon functions have no Perl public binding.

=cut
