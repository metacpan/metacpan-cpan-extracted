package Math::RiceMath::Activity::FFI;
use strict;
use warnings;

## no critic (Modules::ProhibitMultiplePackages) -- ABI records belong to this internal loader.
sub records {
    require FFI::Platypus::Record;
    {

        package Math::RiceMath::Activity::FFI::Detail;
        FFI::Platypus::Record::record_layout_1(
            qw(sint32 code uint32 set uint64 expected uint64 found uint64 index
                double expected_value double found_value),
            'string(32)'  => 'field',
            'string(128)' => 'reason'
        );
    }
    {

        package Math::RiceMath::Activity::FFI::Nrtl;
        FFI::Platypus::Record::record_layout_1(
            qw(size_t n opaque a size_t a_len opaque b size_t b_len
                opaque e size_t e_len opaque f size_t f_len opaque alpha size_t alpha_len)
        );
    }
    {

        package Math::RiceMath::Activity::FFI::Regular;
        FFI::Platypus::Record::record_layout_1(
            qw(opaque v size_t v_len opaque delta size_t delta_len));
    }
    return;
}

use Carp qw(croak);
use Config;
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::Activity::Error;
my $ffi;
my @classes = qw(UnknownError InvalidInput NoValue NotConverged NullPointer Panic UnknownError);

sub library_names {
    my ($os) = @_;
    $os //= $^O;
    return qw(ricemath_activity_capi.dll libricemath_activity_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_activity_capi.dylib')                          if $os eq 'darwin';
    return ('libricemath_activity_capi.so');
}

sub not_found {
    my ($detail) = @_;
    my @names = library_names();
    Math::RiceMath::Activity::Error::LibraryNotFound->throw( message =>
              "Library not found: set RICEMATH_ACTIVITY_LIB to the path of $names[0]; $detail; "
            . 'prebuilt archives: https://github.com/ricemath/ricemath-activity/releases' );
    return;
}

sub first_file {
    my (@dirs) = @_;
    for my $dir ( grep { defined && length } @dirs ) {
        for my $name ( library_names() ) {
            my $file = File::Spec->catfile( $dir, $name );
            return $file if -f $file;
        }
    }
    return;
}

sub find_library {
    my $override = $ENV{RICEMATH_ACTIVITY_LIB};
    if ( defined $override && length $override ) {
        return $override if -f $override;
        not_found("RICEMATH_ACTIVITY_LIB names a missing file: $override");
    }
    my $alien = eval {
        require Alien::RiceMath;
        [ Alien::RiceMath->dynamic_libs ];
    };
    if ( ref $alien eq 'ARRAY' ) {
        my ($hit) = grep {-f} @{$alien};
        return $hit if $hit;
    }
    my $found
        = first_file( map { File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Activity) ) }
            @INC );
    return $found if $found;
    my $checked = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_activity_capi' );
    };
    return $checked if defined $checked && -f $checked;
    my @search = map { split /\Q$Config::Config{path_sep}\E/xms, $ENV{$_} // q{} }
        qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    push @search, split /;/xms, $ENV{PATH} // q{} if $^O eq 'MSWin32';
    push @search, qw(/usr/local/lib /usr/lib /opt/homebrew/lib);
    $found = first_file(@search);
    return $found if $found;
    $found = first_file(
        File::Spec->rel2abs(
            File::Spec->catdir( dirname(__FILE__), qw(.. .. .. .. .. target release) )
        )
    );
    return $found if $found;
    return not_found('no library in the search path');
}

sub library {
    return $ffi if $ffi;
    my $path = find_library();
    require FFI::Platypus;
    require FFI::Platypus::Buffer;
    records();
    my $loaded = FFI::Platypus->new( api => 2 );
    $loaded->lib($path);
    $ffi = $loaded;
    return $ffi;
}

sub buffer {
    my ( $values, $format, $keep ) = @_;
    push @{$keep}, pack( $format . '*', @{$values} );

    # Even empty C slices require a nonnull address.
    $keep->[-1] = "\0" if !length $keep->[-1];
    my ($pointer) = FFI::Platypus::Buffer::scalar_to_buffer( $keep->[-1] );
    return $pointer;
}

sub check {
    my ( $status, $detail ) = @_;
    return if !$status;
    my $kind = $status % 256;
    my $name
        = library()->function( 'rm_activity_error_kind_name', ['sint32'], 'string' )->call($kind);
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $name,
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef,
        field     => unpack( 'Z*', $detail->field ),
        reason    => unpack( 'Z*', $detail->reason )
    );
    my $bit = 1;
    for my $key (qw(expected found index expected_value found_value)) {
        $fields{$key} = $detail->set & $bit ? $detail->$key : undef;
        $bit *= 2;
    }
    $fields{message} = "$name: $fields{field}: $fields{reason}";
    my $class = $classes[$kind] // 'UnknownError';
    "Math::RiceMath::Activity::Error::$class"->throw(%fields);
    return;
}

sub model_record {
    my ( $family, $first, $parameters, $format, $keep ) = @_;
    if ( $family eq 'regular' ) {
        return Math::RiceMath::Activity::FFI::Regular->new(
            v         => buffer( $first, $format, $keep ),
            v_len     => scalar @{$first},
            delta     => buffer( $parameters, $format, $keep ),
            delta_len => scalar @{$parameters}
        );
    }
    my $model = Math::RiceMath::Activity::FFI::Nrtl->new( n => $first->{n} );
    for my $key (qw(a b e f alpha)) {
        my $v = $key eq 'alpha' ? $parameters : ( $first->{$key} // [] );
        $model->$key( buffer( $v, $format, $keep ) );
        my $len = "${key}_len";
        $model->$len( scalar @{$v} );
    }
    return $model;
}

sub binding {
    my ( $name, $family, $scalar, $f32 ) = @_;
    $name .= '_f32' if $f32;
    my $type  = $f32                ? 'float'         : 'double';
    my @types = $family eq 'binary' ? ( ($type) x 3 ) : ( 'opaque', $type, 'opaque', 'size_t' );
    push @types, 'opaque', 'size_t' if $family eq 'nrtl' && !$scalar;
    push @types, 'opaque';
    push @types, 'size_t' if $family ne 'binary' && !$scalar;
    push @types, 'record(Math::RiceMath::Activity::FFI::Detail)*';
    my $native;
    return sub {
        $native //= library()->function( $name, \@types, 'sint32' );
        my @args = @_;
        my ( @keep, @call );
        my $format = $f32 ? 'f' : 'd';
        my ( $out, $work, $work_buffer );
        if ( $family eq 'binary' ) { @call = @args; $out = [ (0) x ( $scalar ? 1 : 2 ) ] }
        else {
            my ( $first, $parameters, $t, $x, @tail ) = @args;
            my $model = model_record( $family, $first, $parameters, $format, \@keep );
            $work = shift @tail if $family eq 'nrtl' && !$scalar;
            @call = ( 0, $t, buffer( $x, $format, \@keep ), scalar @{$x} );

            # Keep the record alive until the native call returns.
            push @keep, ${$model};
            ( $call[0] ) = FFI::Platypus::Buffer::scalar_to_buffer( $keep[-1] );
            if ( defined $work ) {
                push @call, buffer( $work, 'd', \@keep ), scalar @{$work};
                $work_buffer = $#keep;
            }
            $out = $scalar ? [0] : shift @tail;
        }
        push @call, buffer( $out, $format, \@keep );
        my $output_buffer = $#keep;
        push @call, scalar @{$out} if $family ne 'binary' && !$scalar;
        my $detail = Math::RiceMath::Activity::FFI::Detail->new;
        check( $native->call( @call, $detail ), $detail );
        @{$out}  = unpack( $format . '*', $keep[$output_buffer] );
        @{$work} = unpack( 'd*',          $keep[$work_buffer] ) if defined $work;
        return $scalar ? $out->[0] : $out;
    };
}

sub table_bytes {
    my ( $table, $format, $keep ) = @_;
    my @fields = ( $table->{n} );
    for my $key (qw(a b e f)) {
        my $values = $table->{$key} // [];
        push @fields, buffer( $values, $format, $keep ), scalar @{$values};
    }
    return pack 'J*', @fields;
}

sub part3_model {
    my ( $name, $args, $format, $keep ) = @_;
    return table_bytes( shift @{$args}, $format, $keep ) if $name =~ /wilson/xms;
    if ( $name =~ /uniquac/xms ) {
        my ( $r, $q, $tau ) = splice @{$args}, 0, 3;
        return table_bytes( $tau, $format, $keep ) . pack 'J*',
            buffer( $r, $format, $keep ), scalar @{$r},
            buffer( $q, $format, $keep ), scalar @{$q};
    }
    my ( $groups, $psi ) = splice @{$args}, 0, 2;
    my @fields = ( $groups->{n}, $groups->{m} );
    for my $key (qw(r q main nu)) {
        my $values = $groups->{$key};
        push @fields, buffer( $values, $key eq 'main' ? 'J' : $format, $keep ), scalar @{$values};
    }
    return pack( 'J*', @fields ) . table_bytes( $psi, $format, $keep );
}

sub phase_closure {
    my ( $callback, $type, $format, $exception ) = @_;
    require FFI::Platypus::Memory;
    return library()->closure(
        sub {
            my ( $input, $n, $output ) = @_;
            my $ok = eval {
                my $x   = library()->cast( 'opaque', "$type\[$n\]", $input );
                my $out = [ (0) x $n ];
                $callback->( $x, $out );
                croak 'callback output length changed' if @{$out} != $n;
                my $bytes    = pack $format . '*', @{$out};
                my ($source) = FFI::Platypus::Buffer::scalar_to_buffer($bytes);
                FFI::Platypus::Memory::memcpy( $output, $source, length $bytes );
                1;
            };
            if ( !$ok ) { @{$exception} = ($@); return 'NaN' + 0 }
            return 0;
        }
    );
}

sub part3_types {
    my ( $length, $phase, $type, $scratch, $scalar ) = @_;
    my @types
        = $length ? qw(size_t size_t opaque)
        : $phase  ? ( qw(opaque size_t opaque size_t), "(opaque,size_t,opaque)->$type" )
        :           ( 'opaque', $type, qw(opaque size_t) );
    push @types, qw(opaque size_t) if $scratch;
    push @types, 'opaque'          if !$length;
    push @types, 'size_t'          if !$scalar || $phase;
    push @types, 'opaque'          if $phase;
    push @types, 'record(Math::RiceMath::Activity::FFI::Detail)*';
    return @types;
}

sub model_call {
    my ( $name, $args, $format, $keep ) = @_;
    push @{$keep}, part3_model( $name, $args, $format, $keep );
    my ($model) = FFI::Platypus::Buffer::scalar_to_buffer( $keep->[-1] );
    my ( $t, $x ) = splice @{$args}, 0, 2;
    return ( $model, $t, buffer( $x, $format, $keep ), scalar @{$x} );
}

sub part3_options {
    my ( $name, $f32 ) = @_;
    my $length      = $name =~ /work_len/xms;
    my $phase       = $name =~ /(?:bubble|dew)_pressure/xms;
    my $dew         = $name =~ /dew_pressure/xms;
    my $scalar      = $name =~ /gibbs_excess/xms || $phase || $length;
    my $scratch     = !$length && ( !$scalar || $name =~ /unifac/xms || $dew );
    my $type        = $f32    ? 'float' : 'double';
    my $format      = $length ? 'J'     : $f32 ? 'f' : 'd';
    my $work_format = $phase  ? $format : 'd';
    return ( $length, $phase, $scalar, $scratch, $type, $format, $work_format );
}

sub part3 {
    my ( $name, $f32 ) = @_;
    my ( $length, $phase, $scalar, $scratch, $type, $format, $work_format )
        = part3_options( $name, $f32 );
    my @types = part3_types( $length, $phase, $type, $scratch, $scalar );
    $name .= '_f32' if $f32 && !$length;
    my $native;
    return sub {
        $native //= library()->function( $name, \@types, 'sint32' );
        my @args = @_;
        my ( @keep, @call, @exception );
        my ( $work, $work_index, $out, $closure );
        if    ($length) { @call = @args; $out = [0] }
        elsif ($phase) {
            my ( $psat, $x, $callback ) = splice @args, 0, 3;
            $closure = phase_closure( $callback, $type, $format, \@exception );
            @call    = (
                buffer( $psat, $format, \@keep ),
                scalar @{$psat},
                buffer( $x, $format, \@keep ),
                scalar @{$x}, $closure
            );
        }
        else {
            @call = model_call( $name, \@args, $format, \@keep );
        }
        if ($scratch) {
            $work = shift @args;
            push @call, buffer( $work, $work_format, \@keep ), scalar @{$work};
            $work_index = $#keep;
        }
        $out //= $scalar && !$phase ? [0] : shift @args;
        push @call, buffer( $out, $format, \@keep );
        my $out_index = $#keep;
        push @call, scalar @{$out}                 if !$scalar || $phase;
        push @call, buffer( [0], $format, \@keep ) if $phase;
        my $detail = Math::RiceMath::Activity::FFI::Detail->new;
        my $status = $native->call( @call, $detail );
        die $exception[0] if @exception;    ## no critic (ErrorHandling::RequireCarping) -- Rethrow the original callback exception unchanged.
        check( $status, $detail );
        @{$out}  = unpack $format . '*',      $keep[$out_index];
        @{$work} = unpack $work_format . '*', $keep[$work_index] if $scratch;
        return $phase ? unpack( $format, $keep[-1] ) : $scalar ? $out->[0] : $out;
    };
}

1;
__END__
=head1 NAME

Math::RiceMath::Activity::FFI - internal native loader and ABI records

=head1 DESCRIPTION

Internal loader; use L<Math::RiceMath::Activity>.

=cut
