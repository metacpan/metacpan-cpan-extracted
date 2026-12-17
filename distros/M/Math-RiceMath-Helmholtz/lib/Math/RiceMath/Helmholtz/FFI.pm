package Math::RiceMath::Helmholtz::FFI;
use strict;
use warnings;
use Carp                             qw(croak);
use Math::RiceMath::Helmholtz::Error ();
my ( $ffi, %classes, %functions );
my %layouts = (
    ancillary   => 'n t',
    planck      => 'v theta',
    ideal_power => 'n t',
    power       => 'n d:uint32 t l:uint32 gamma',
    gauss       => 'n d:uint32 t eta beta gamma epsilon',
    nonanalytic => 'n a b beta big_a big_b big_c big_d',
    double_exp  => 'n d:uint32 t ld:uint32 gd lt:uint32 gt',
    ideal       => 'a1 a2 c power:ideal_power[] planck:planck[]',
    residual    => 'power:power[] gauss:gauss[] nonanalytic:nonanalytic[]',
    fluid       =>
        't_red rho_red r molar_mass t_crit p_crit rho_crit rho_max ideal:ideal residual:residual',
    derivs            => 'a a_d a_t a_dd a_dt a_tt',
    spinodal          => 'rho_v rho_l',
    saturation        => 't rho_l rho_v iterations:uint32',
    state             => 'p z u h s a g cv cp w dp_drho dp_dt ln_phi',
    state_derived     => 'kappa_t alpha_p mu_jt kappa_s gamma kappa_isentropic',
    saturation_t      => 'p rho_l rho_v iterations:uint32',
    vaporization      => 'sat:saturation_t dh ds dp_dt',
    saturation_slopes => 'vap:vaporization drho_l_dt drho_v_dt dh_l_dt dh_v_dt c_sat_l c_sat_v',
    flash             => 'phase:sint32 rho state:state',
    px_flash          => 't rho quality',
    quality_flash     => 't p rho_l rho_v rho u h s',
    density_flash     => 'phase:sint32 quality state:state flash:quality_flash',
    scalar            => 'value',
    detail            =>
        'code:sint32 set:uint32 expected:uint64 found:uint64 index:uint64 expected_value:double found_value:double field:string(32) reason:string(128)',
);

sub layout {
    my ( $kind, $prefix ) = @_;
    $prefix //= q{};
    my @fields;
    for my $item ( split /\s+/xms, $layouts{$kind} ) {
        my ( $name, $type ) = split /:/xms, $item;
        if ( defined $type && exists $layouts{$type} ) {
            push @fields, layout( $type, "$prefix$name" . q{_} );
        }
        else { push @fields, [ $prefix . $name, $type // 'real' ]; }
    }
    return @fields;
}

sub init {
    return if $ffi;
    require Math::RiceMath::Helmholtz;
    my $path = Math::RiceMath::Helmholtz::library_path();
    require FFI::Platypus;
    require FFI::Platypus::Record;
    require FFI::Platypus::Buffer;
    my $loader = FFI::Platypus->new( api => 2 );
    $loader->lib($path);

    for my $precision (qw(double float)) {
        for my $kind ( sort keys %layouts ) {
            my $class = __PACKAGE__ . q{::} . $kind . q{_} . $precision;
            my @fields;
            for my $field ( layout($kind) ) {
                my ( $name, $type ) = @{$field};
                $type = $precision if $type eq 'real';
                if ( $type =~ /\[\]\z/xms ) {
                    push @fields, "'opaque','$name','size_t','${name}_len'";
                }
                else { push @fields, "'$type','$name'"; }
            }

            # The package and layout contain only the fixed ABI table above.
            ## no critic (BuiltinFunctions::ProhibitStringyEval) -- Record layouts require the generated package as caller.
            my $built = eval "package $class; FFI::Platypus::Record::record_layout_1(\$loader,"
                . join( q{,}, @fields ) . '); 1;';
            croak $@ if !$built;
            $classes{"$kind/$precision"} = $class;
        }
    }
    $ffi = $loader;
    return;
}

sub buffer_pointer {
    my ($bytes)   = @_;
    my ($address) = FFI::Platypus::Buffer::scalar_to_buffer( ${$bytes} );
    return $address;
}
sub pointer { my ($item) = @_; return buffer_pointer($item); }

sub make_record {
    my ( $kind, $precision, $data, $keep ) = @_;
    my $item = $classes{"$kind/$precision"}->new;
    for my $field ( layout($kind) ) {
        my ( $name, $type ) = @{$field};
        my $value = $data;

        # Only fluid embeds another input struct; term names may contain underscores.
        my @path
            = $kind eq 'fluid' && $name =~ /\A(ideal|residual)_(.*)\z/xms ? ( $1, $2 ) : ($name);
        $value = $value->{$_} for @path;
        if ( $type =~ /\A(.*)\[\]\z/xms ) {
            my $array_kind = $1;
            my $bytes      = join q{},
                map { ${ make_record( $array_kind, $precision, $_, $keep ) } } @{$value};
            $bytes = "\0" if !length $bytes;
            push @{$keep}, \$bytes;
            $item->$name( buffer_pointer( \$bytes ) );
            my $len = $name . '_len';
            $item->$len( scalar @{$value} );
        }
        else { $item->$name($value); }
    }
    push @{$keep}, $item;
    return $item;
}

sub c_text { my ($text) = @_; $text =~ s/\0.*\z//xms; return $text; }

sub call {
    my ( $row, $precision, @args ) = @_;
    init();
    my ( $name, $result_kind, @spec ) = @{$row};
    croak "$name expects " . scalar(@spec) . ' arguments' if @args != @spec;
    my ( @types, @values, @keep );
    for my $spec (@spec) {
        my ( $arg, $type ) = split /:/xms, $spec;
        my $value = shift @args;
        if ( exists $layouts{$type} ) {
            push @types,  'opaque';
            push @values, pointer( make_record( $type, $precision, $value, \@keep ) );
        }
        elsif ( $type =~ /\A(.*)\[\]\z/xms ) {
            my $kind  = $1;
            my $bytes = join q{},
                map { ${ make_record( $kind, $precision, $_, \@keep ) } } @{$value};
            $bytes = "\0" if !length $bytes;
            push @keep,   \$bytes;
            push @types,  'opaque',                  'size_t';
            push @values, buffer_pointer( \$bytes ), scalar @{$value};
        }
        else { push @types, $type eq 'real' ? $precision : $type; push @values, $value; }
    }
    my $out      = $classes{"$result_kind/$precision"}->new;
    my $detail   = $classes{"detail/$precision"}->new;
    my $cname    = 'rm_helmholtz_' . $name . ( $precision eq 'float' ? '_f32' : q{} );
    my $function = $functions{$cname}
        //= $ffi->function( $cname, [ @types, 'opaque', 'opaque' ], 'sint32' );
    my $status = $function->call( @values, pointer($out), pointer($detail) );
    if ($status) {
        my $kind  = $status % 256;
        my @names = qw(Success InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
        my @kinds
            = qw(success invalid_input no_value no_convergence null_pointer panic unknown_error);
        my %error = (
            status    => $status,
            kind      => $kind,
            kind_name => $kinds[$kind],
            field     => c_text( $detail->field ),
            reason    => c_text( $detail->reason ),
            position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
        );
        my $bit = 1;
        for my $field (qw(expected found index expected_value found_value)) {
            $error{$field} = $detail->$field if $detail->set & $bit;
            $bit *= 2;
        }
        ( 'Math::RiceMath::Helmholtz::Error::' . $names[$kind] )->throw(%error);
    }
    return $out->value if $result_kind eq 'scalar';
    my %result;
    for my $field ( layout($result_kind) ) { my $key = $field->[0]; $result{$key} = $out->$key; }
    return \%result;
}
1;
__END__
=head1 NAME

Math::RiceMath::Helmholtz::FFI - Internal ABI records and loader

=head1 DESCRIPTION

Loads lazily through the main module's native library search. Records follow the C header in native layout.
Input storage and error details belong to each invocation.

=cut
