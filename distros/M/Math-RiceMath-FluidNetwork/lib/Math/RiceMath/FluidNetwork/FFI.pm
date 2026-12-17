package Math::RiceMath::FluidNetwork::FFI;
#<<<
use strict; use warnings; use File::Basename qw(dirname); use File::Spec (); use Encode qw(encode); use Carp qw(croak); use Math::RiceMath::FluidNetwork::Error (); my ( $ffi, %layout );
sub record_class {
    my ( $name, @fields ) = @_; my $class = __PACKAGE__ . '::' . $name;
    if (@fields) {
        $layout{$name} = [ map { $fields[ 2 * $_ + 1 ] } 0 .. @fields / 2 - 1 ];
        ## no critic (BuiltinFunctions::ProhibitStringyEval) -- Record layout uses the caller package.
        eval "package $class; FFI::Platypus::Record::record_layout_1(\@fields); 1;" or croak $@;
    }
    return $class;
}
sub loader {
    return $ffi if $ffi;
    my $path = Math::RiceMath::FluidNetwork::library_path();
    require FFI::Platypus;
    require FFI::Platypus::Record;
    require FFI::Platypus::Buffer;
    require FFI::Platypus::Memory;
    $ffi = FFI::Platypus->new( api => 2 ); $ffi->lib($path); record_class( 'Slice', opaque => 'data', size_t => 'len' );
    record_class( 'Detail', sint32 => 'code', uint32 => 'set', uint64 => 'expected', uint64 => 'found',
        uint64 => 'index', double => 'expected_value', double => 'found_value',
        'string(32)' => 'field', 'string(128)' => 'reason' ); record_class( 'Counts', map { ( size_t => $_ ) } qw(junctions reservoirs tanks pipes) );
    record_class( 'Parsed', sint32 => 'units', sint32 => 'headloss' );
    for my $type (qw(double float)) {
        record_class( "Junction$type", $type => 'elevation', $type => 'demand' ); record_class( "Fixed$type", $type => 'head' );
        record_class( "Tank$type", map { ( $type => $_ ) } qw(elevation init_level min_level max_level diameter) ); record_class( "Pipe$type", size_t => 'start', size_t => 'end',
            ( map { ( $type => $_ ) } qw(length diameter roughness minor_loss) ), sint32 => 'open', ( $ffi->sizeof('size_t') == 8 ? ( uint32 => '_pad' ) : () ) );
        record_class( "Options$type", $type => 'tolerance', size_t => 'max_iterations' ); record_class( "Law$type", sint32 => 'kind', $type => 'viscosity' );
        record_class( "EpsModel$type", ( map { ( opaque => $_, size_t => "${_}_len" ) } qw(junctions reservoirs tanks pipes) ), sint32 => 'law_kind', $type => 'law_viscosity',
            opaque => 'pattern', size_t => 'pattern_len', $type => 'pattern_step', $type => 'hydraulic_step', size_t => 'steps' );
        record_class( "EpsBuffers$type", opaque => 'work', size_t => 'work_len', opaque => 'scratch', size_t => 'scratch_len' );
        record_class( "EpsResults$type", map { ( opaque => $_, size_t => "${_}_len" ) } qw(heads flows levels) );
        record_class( "Stats$type", size_t => 'iterations', $type => 'change', ( $type eq 'float' && $ffi->sizeof('size_t') == 8 ? ( uint32 => '_pad' ) : () ) );
        for my $name (qw(Network Tables)) {
            my @names = $name eq 'Network' ? qw(junctions fixed pipes scratch)
                : qw(junction_ids junctions reservoir_ids reservoirs tank_ids tanks pipe_ids pipes scratch);
            record_class( "$name$type", map { ( opaque => $_, size_t => "${_}_len" ) } @names );
        }
    }
    return $ffi;
}
sub hash_record {
    my ( $name, $object ) = @_; return { map { $_ => $object->$_ } grep { $_ ne '_pad' } @{ $layout{$name} } };
}
sub buffer {
    my ( $bytes, $keep ) = @_;
    $bytes .= "\0"; push @{$keep}, \$bytes; return FFI::Platypus::Buffer::scalar_to_pointer( ${ $keep->[-1] } );
}
sub slice {
    my ( $bytes, $len, $keep ) = @_; return record_class('Slice')->new( data => buffer( $bytes, $keep ), len => $len );
}
sub models {
    my ( $name, $data, $type, $keep ) = @_; my %sizes = ( junctions => "Junction$type", fixed => "Fixed$type", reservoirs => "Fixed$type",
        tanks => "Tank$type", pipes => "Pipe$type" ); my %fields;
    for my $field ( @{ $layout{"$name$type"} } ) {
        next if $field =~ m{_len\z}msx; my $items = $data->{$field} // []; my $bytes = $field eq 'scratch' ? "\0" x $data->{_scratch}
            : $name eq 'Tables' ? "\0" x ( @{$items} * record_class( $sizes{$field} // 'Slice' )->_ffi_record_size )
            : join q{}, map { ${ record_class( $sizes{$field} // 'Slice' )->new( %{$_} ) } } @{$items};
        $fields{$field} = buffer( $bytes, $keep );
        $fields{"${field}_len"} = $field eq 'scratch' ? length($bytes) : scalar @{$items};
    }
    return record_class("$name$type")->new(%fields);
}
sub read_tables {
    my ( $tables, $object, $type ) = @_; my %classes = ( junctions => "Junction$type", reservoirs => "Fixed$type", tanks => "Tank$type", pipes => "Pipe$type" );
    for my $field ( keys %{$tables} ) {
        next if $field eq '_scratch'; my $class = record_class( $classes{$field} // 'Slice' ); my @items; my $length = "${field}_len";
        for my $index ( 0 .. $object->$length - 1 ) {
            my $bytes = FFI::Platypus::Buffer::buffer_to_scalar( $object->$field + $index * $class->_ffi_record_size, $class->_ffi_record_size );
            my $item = bless \$bytes, $class; push @items, $classes{$field} ? hash_record( $classes{$field}, $item )
                : FFI::Platypus::Buffer::buffer_to_scalar( $item->data, $item->len );
        }
        @{ $tables->{$field} } = @items;
    }
    return;
}
sub loss_closure {
    my ( $api, $loss, $pack, $exception ) = @_; return $api->closure( sub {
        my ( $index, $q, $pointer ) = @_; my $bytes; my $ok = eval { my $pair = $loss->( $index, $q ); croak "loss must return two values" if ref $pair ne 'ARRAY' || @{$pair} != 2; $bytes = pack $pack, @{$pair}; 1; };
        if ( !$ok ) { ${$exception} = $@; $bytes = pack $pack, ('NaN' + 0) x 2; }
        my ( $source, $len ) = FFI::Platypus::Buffer::scalar_to_buffer($bytes);
        FFI::Platypus::Memory::memcpy( $pointer, $source, $len );
    } );
}
sub flat { my @values = @_; return map { ref $_ ? flat( @{$_} ) : $_ } @values; }
sub simple_args {
    my ( $name, $args, $context, @values ) = @_; my ( $type, $pack, $types, $call, $keep ) = @{$context}; my %records = ( tank => 'Tank', pipe => 'Pipe', law => 'Law' ); my @names = split /[ ]/msx, $args;
    for my $index ( 0 .. $#values ) {
        my $value = $values[$index];
        if ( ref $value eq 'HASH' ) {
            my $class = record_class( $records{ $names[$index] } . $type ); push @{$types}, 'record(' . $class . ')' . ( $names[$index] eq 'law' ? q{} : q{*} ); push @{$call}, $class->new( %{$value} );
        } elsif ( ref $value eq 'ARRAY' ) {
            my $bytes = pack $pack, flat( @{$value} ); push @{$types}, 'opaque'; push @{$call}, buffer( $bytes, $keep );
            if ( $name =~ m{\A(?:pattern_factor|curve_tank)}msx ) { push @{$types}, 'size_t'; push @{$call}, scalar @{$value}; }
        } else { push @{$types}, $name eq 'flow_unit_factor' ? 'sint32' : $type; push @{$call}, $value; }
    }
    return;
}
sub eps_call {
    my ( $context, $v ) = @_; my ( $type, $pack, $types, $call, $keep, $updates ) = @{$context}; my ( $m, %f, %sizes ) = ( $v->{model} );
    %sizes = ( junctions => "Junction$type", reservoirs => "Fixed$type", tanks => "Tank$type", pipes => "Pipe$type" ); my $count = 1;
    for my $field ( sort keys %sizes ) {
        my $items = $m->{$field} // []; my $bytes = join q{}, map { ${ record_class( $sizes{$field} )->new( %{$_} ) } } @{$items};
        $f{$field} = buffer( $bytes, $keep ); $f{"${field}_len"} = scalar @{$items}; $count += @{$items};
    }
    my $pattern = $m->{pattern} // []; my $bytes = pack $pack, @{$pattern}; my $steps = $m->{steps} // 0;
    @f{qw(law_kind law_viscosity pattern pattern_len pattern_step hydraulic_step steps)} = ( $m->{law}{kind}, $m->{law}{viscosity}, buffer( $bytes, $keep ), scalar @{$pattern}, $m->{pattern_step}, $m->{hydraulic_step}, $steps );
    my $scratch = "\0" x ( ( 256 + 8 * ( $steps + 1 ) ) * $count ); my %b = ( scratch => buffer( $scratch, $keep ), scratch_len => length $scratch );
    my %r; my @parts = ( [ \%b, $v->{buffers}, 'work' ], [ \%r, $v->{results}, qw(heads flows levels) ] );
    for my $part (@parts) {
        my ( $target, $source, @fields ) = @{$part};
        for my $field (@fields) {
            my $array = $source->{$field}; my $data = pack $pack, @{$array}; $target->{$field} = buffer( $data, $keep ); $target->{"${field}_len"} = scalar @{$array}; push @{$updates}, [ $array, $keep->[-1] ];
        }
    }
    push @{$types}, map { 'record(' . record_class("$_$type") . ')' } qw(EpsModel Options EpsBuffers EpsResults);
    push @{$call}, record_class("EpsModel$type")->new(%f), record_class("Options$type")->new( %{ $v->{options} } ), record_class("EpsBuffers$type")->new(%b), record_class("EpsResults$type")->new(%r);
    return;
}
sub complex_call {
    my ( $context, @values ) = @_; my ( $args, $mode, $type, $pack, $types, $call, $keep, $updates ) = @{$context}; my ( $out, $exception ); my %v; @v{ split /[ ]/msx, $args } = @values;
        if ( $mode eq 'eps' ) { eps_call( [ $type, $pack, $types, $call, $keep, $updates ], \%v ); return ( undef, undef ); }
        if ( exists $v{text} ) {
            my $bytes = encode( 'UTF-8', $v{text} ); push @{$types}, 'opaque', 'size_t'; push @{$call}, buffer( $bytes, $keep ), length($bytes);
            if ( $mode eq 'read' ) {
                my $n = 1; $n += @{ $v{tables}->{$_} // [] } for qw(junctions reservoirs tanks pipes);
                my %input = ( %{ $v{tables} }, _scratch => 256 * $n ); push @{$types}, 'record(' . record_class("Tables$type") . ')';
                my $tables = models( 'Tables', \%input, $type, $keep ); push @{$call}, $tables; push @{$updates}, [ $v{tables}, $tables, $type ];
            }
        }
        if ( exists $v{net} ) {
            my $n = 1; $n += @{ $v{net}->{$_} // [] } for qw(junctions fixed pipes);
            my %net = ( %{ $v{net} }, _scratch => 256 * $n ); push @{$types}, 'record(' . record_class("Network$type") . ')'; push @{$call}, models( 'Network', \%net, $type, $keep );
        }
        if ( $mode eq 'gga' ) {
            push @{$types}, "(size_t,$type,opaque,opaque)->void", 'opaque', 'record(' . record_class("Options$type") . ')'; push @{$call}, loss_closure( loader(), $v{loss}, $pack, \$exception ), undef, record_class("Options$type")->new( %{ $v{options} } );
        }
        for my $field ( grep { exists $v{$_} } qw(a b work heads flows) ) {
            my $bytes = pack $pack, @{ $v{$field} }; my $pointer = buffer( $bytes, $keep ); push @{$types}, 'opaque', 'size_t'; push @{$call}, $pointer, scalar @{ $v{$field} }; push @{$updates}, [ $v{$field}, $keep->[-1] ];
        }
        if ( $mode eq 'ldlt' ) {
            push @{$types}, 'record(' . record_class('Slice') . ')'; push @{$call}, slice( "\0" x ( 64 + 16 * ( @{ $v{a} } + @{ $v{b} } ) ),
                64 + 16 * ( @{ $v{a} } + @{ $v{b} } ), $keep );
        }
        my %outputs = ( counts => 'Counts', read => 'Parsed', gga => "Stats$type" );
        if ( $outputs{$mode} ) {
            $out = record_class( $outputs{$mode} )->new; push @{$types}, 'record(' . record_class( $outputs{$mode} ) . ')*'; push @{$call}, $out;
        }
    return ( $out, \$exception );
}
sub invoke {
    my ( $name, $args, $mode, $single, @values ) = @_;
    croak "Wrong argument count for $name" if @values != split /[ ]/msx, $args;
    my $api = loader(); my $type = $single ? 'float' : 'double'; my $pack = $single ? 'f*' : 'd*'; my ( @types, @call, @keep, @updates, $out, $exception );
    my %width = ( scalar => 1, size => 1, pair => 2, trio => 3 );
    if ( $width{$mode} ) {
        my $output_type = $mode eq 'size' ? 'size_t' : $type;
        if ( $mode eq 'size' ) { @types = ('size_t') x @values; @call = @values; } else { simple_args( $name, $args, [ $type, $pack, \@types, \@call, \@keep ], @values ); }
        $out = [ (0) x $width{$mode} ]; push @types, "$output_type\[" . @{$out} . "\]"; push @call, $out;
    } else {
        ( $out, $exception ) = complex_call( [ $args, $mode, $type, $pack, \@types, \@call, \@keep, \@updates ], @values );
    }
    my $detail = record_class('Detail')->new; push @types, 'record(' . record_class('Detail') . ')*'; push @call, $detail;
    my $status = $api->function( 'rm_fluidnetwork_' . $name . ( $single ? '_f32' : q{} ), \@types, 'sint32' )->call(@call);
    croak ${$exception} if $exception && defined ${$exception};
    Math::RiceMath::FluidNetwork::Error->throw( $status, $detail ) if $status;
    for my $update (@updates) {
        if ( ref $update->[0] eq 'HASH' ) { read_tables( @{$update} ); }
        else { @{ $update->[0] } = unpack $pack, substr ${ $update->[1] }, 0, -1; }
    }
    return result_value( $mode, $type, $out );
}
sub result_value {
    my ( $mode, $type, $out ) = @_; return $mode eq 'pair' || $mode eq 'trio' ? $out : $out->[0] if ref $out eq 'ARRAY'; my %outputs = ( counts => 'Counts', read => 'Parsed', gga => "Stats$type" );
    return hash_record( $outputs{$mode}, $out ) if $out;
    return;
}
1;
#>>>
__END__
=head1 NAME

Math::RiceMath::FluidNetwork::FFI - Internal C ABI marshaling

=head1 DESCRIPTION

Internal loader, records and call adapter. Each call owns its buffers and error detail.

=cut
