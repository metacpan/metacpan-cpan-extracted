package AmberDB::Base::Index;

use 5.016;
use warnings;
use Carp qw(croak cluck);

our $VERSION = '5.26.8';
my $CREATED  = '2021-05-24';

# =====================================================================
# OPERATOR AND FIELD RESOLUTION HELPERS (Shared across Index modules)
# =====================================================================

# $adb->_cmp_op($a, $op, $b);
# ------------------------------------------------
sub _cmp_op {

    my ( $self, $a, $op, $b ) = @_;

    return 0 unless defined $a && $a ne '' && defined $b && $b ne '';
    my $num = ( $a =~ /^-?[0-9.]+$/ && $b =~ /^-?[0-9.]+$/ );
    if    ( $op eq 'eq' || $op eq '==' ) { return $num ? $a == $b : $a eq $b }
    elsif ( $op eq 'ne' || $op eq '!=' ) { return $num ? $a != $b : $a ne $b }
    elsif ( $op eq '>'  )                { return $a >  $b }
    elsif ( $op eq '>=' )                { return $a >= $b }
    elsif ( $op eq '<'  )                { return $a <  $b }
    elsif ( $op eq '<=' )                { return $a <= $b }
    return 0;
}

# $adb->_resolve_field_value($table_info, \@record, $field_spec);
# ------------------------------------------------
sub _resolve_field_value {

    my ( $self, $table_info, $record, $field_spec, $rdbm_recs ) = @_;

    return '' unless defined $field_spec && defined $record && ref($record) eq 'ARRAY';

    # 1. Relational RDBM or Nested Array: "2->14"
    if ( $field_spec =~ /^(\d+)->(\d+)$/ ) {
        my ( $b1, $b2 ) = ( $1, $2 );
        my $blk_info = $table_info->{blocks}->[$b1] if ref($table_info) eq 'HASH' && $table_info->{blocks};

        # RDBM relational resolution
        if ( $blk_info && $blk_info->{rdbm} ) {
            my $ref_table;
            if ( ref( $blk_info->{rdbm} ) eq 'HASH' ) {
                $ref_table = $blk_info->{rdbm}->{table};
            }
            elsif ( $blk_info->{rdbm} =~ /^([\w\-]+)[;:,]/ ) {
                $ref_table = $1;
            }

            if ($ref_table) {
                my $ref_info = $self->table_info($ref_table);
                if ( $self->config('use_simple') || ( $ref_info && $ref_info->{use_simple} ) ) {
                    cluck "[AMBERDB_SCHEMA] Cannot resolve RDBM relation to simple table '$ref_table'\n";
                    return '';
                }
            }

            my $ref_id = $record->[$b1];
            if ( $ref_table && defined $ref_id && $ref_id ne '' ) {
                # 1. AmberDB resmi L1 cache'den dogrudan oku ($self->get_cache)
                my $cached_rec = $self->get_cache( $ref_table, $ref_id );
                if ( defined $cached_rec ) {
                    my @rec = ref($cached_rec) eq 'ARRAY' ? @$cached_rec : ($cached_rec);
                    return $rec[$b2] // '';
                }

                # 2. Onceden getirilmis toplu rdbm_recs hashi varsa oku ve cache'e yaz
                if ( $rdbm_recs && $rdbm_recs->{$ref_table} && exists $rdbm_recs->{$ref_table}->{$ref_id} ) {
                    my $ref_rec = $rdbm_recs->{$ref_table}->{$ref_id};
                    $self->set_cache( $ref_table, $ref_id, $ref_rec );
                    return ( ref($ref_rec) eq 'ARRAY' ? $ref_rec->[$b2] : $ref_rec ) // '';
                }

                # 3. Geriye donuk tekil okuma: saf table_readid kullan ve cache'e kaydet
                my $ref_path = $self->table_path($ref_table) . "." . ( $self->{db_ext} || 'db' );
                my @ref_rec  = $self->table_readid( $ref_path, $ref_id );
                if (@ref_rec) {
                    $self->set_cache( $ref_table, $ref_id, \@ref_rec );
                    return $ref_rec[$b2] // '';
                }
                return '';
            }
            return '';
        }
        # Nested Array Reference
        elsif ( ref( $record->[$b1] ) eq 'ARRAY' ) {
            return $record->[$b1]->[$b2] // '';
        }
        # Tab/comma separated string
        else {
            my $raw = $record->[$b1] // '';
            my @parts = split /[\t,]/, $raw;
            return $parts[$b2] // '';
        }
    }

    # 2. Direct Field: 5
    return $record->[$field_spec] // '';
}

# my @vals = $adb->field_to_list($value, [$table_path], [$table_info], [$blk]);
# Converts ARRAY ref, comma/semicolon delimited string or single value to a normalized list.
# When $table_path and $blk are provided, resolves text strings to numeric IDs from .unq (read-only).
# ------------------------------------------------
sub field_to_list {

    my $self  = shift;
    my $value = shift;

    return () unless defined $value && $value ne '';

    # Optional mode argument ('read' or 'write') for backward compatibility
    if ( defined $_[0] && ( $_[0] eq 'read' || $_[0] eq 'write' ) ) {
        shift;
    }

    my @list;

    if ( !ref($value) ) {
        if ( index($value, ',') == -1 && index($value, ';') == -1 ) {
            my $trimmed = $self->trim_space( "$value", 1 );
            push @list, $trimmed if defined $trimmed && $trimmed ne '';
        }
        else {
            for my $part ( split /[,;]/, $value ) {
                my $trimmed = $self->trim_space( $part, 1 );
                push @list, $trimmed if defined $trimmed && $trimmed ne '';
            }
        }
    }
    elsif ( ref($value) eq 'ARRAY' ) {
        my @stack = @$value;
        while (@stack) {
            my $item = shift @stack;
            if ( ref($item) eq 'ARRAY' ) {
                unshift @stack, @$item;
            }
            elsif ( defined $item && $item ne '' ) {
                my $trimmed = $self->trim_space( "$item", 1 );
                push @list, $trimmed if defined $trimmed && $trimmed ne '';
            }
        }
    }

    return @list;
}

sub get_fieldlist {
    my $self = shift;
    return $self->field_to_list(@_);
}

sub set_fieldlist {
    my $self = shift;
    return $self->field_to_list(@_);
}

# my ( $target_table, $target_blk ) = $adb->rdbm_target($table_info, $blk);
# ------------------------------------------------
sub rdbm_target {
    my ( $self, $table_info, $blk ) = @_;
    return if $self->config('use_simple');
    return unless ref($table_info) eq 'HASH' && $table_info->{blocks};
    return if $table_info->{use_simple};
    return unless $blk;

    my $b_def;
    if ( ref( $table_info->{blocks} ) eq 'ARRAY' ) {
        return unless exists $table_info->{blocks}->[$blk];
        $b_def = $table_info->{blocks}->[$blk];
    }
    elsif ( ref( $table_info->{blocks} ) eq 'HASH' ) {
        return unless exists $table_info->{blocks}->{$blk};
        $b_def = $table_info->{blocks}->{$blk};
    }
    else {
        return;
    }
    return unless ref($b_def) eq 'HASH' && $b_def->{rdbm};
    my ( $t, $b );
    if ( ref( $b_def->{rdbm} ) eq 'HASH' ) {
        $t = $b_def->{rdbm}->{table};
        $b = $b_def->{rdbm}->{display} // 1;
    }
    elsif ( $b_def->{rdbm} =~ /^([\w\-]+)[;:,|](\d+)/ ) {
        ( $t, $b ) = ( $1, $2 );
        $b_def->{rdbm} = { table => $t, display => $b };
    }
    return unless defined $t;

    my $target_info = $self->table_info($t);
    return if $target_info && ( $target_info->{use_simple} || ( $target_info->{id_type} && $target_info->{id_type} eq 'ascii' ) );

    return ( $t, $b );
}

# my @record = $self->repeat_fields($table_info, $tableid, @record);
# ------------------------------------------------
sub repeat_fields {

    my ( $self, $table_info, $tableid, @record ) = @_;

    ref($table_info) eq 'HASH' or return @record;

    my $rep_start  = $table_info->{repeat_start};
    my $rep_ids    = $table_info->{repeat_ids};
    my $rep_field  = $table_info->{repeat_field};
    my $rep_search = $table_info->{repeat_search};

    my $has_rep_field  = ( ref($rep_field) eq 'ARRAY' && @$rep_field ) ? 1 : 0;
    my $has_rep_search = ( ref($rep_search) eq 'ARRAY' && @$rep_search ) ? 1 : 0;

    return @record unless $rep_start && ( $rep_ids || $has_rep_field || $has_rep_search );

    my @repeat = ( $rep_start <= $#record ) ? @record[ $rep_start .. $#record ] : ();

    if ($rep_ids) {
        if (@repeat) {
            $record[$rep_ids] = join ",", grep { defined $_ && length($_) } map { ref($_) eq 'ARRAY' ? $_->[0] : $_ } @repeat;
        }
        else {
            $record[$rep_ids] = "" if $rep_ids < @record;
        }
    }

    if ($has_rep_field) {
        my @pairs = ( ref( $rep_field->[0] ) eq 'ARRAY' ) ? @$rep_field : ($rep_field);
        foreach my $pair (@pairs) {
            next unless ref($pair) eq 'ARRAY' && @$pair >= 2;
            my ( $t_blk, $sub_idx ) = @$pair;
            next unless defined $t_blk && $t_blk =~ /^\d+$/ && $t_blk > 0;
            next unless defined $sub_idx && $sub_idx =~ /^\d+$/;

            if (@repeat) {
                my %uniq;
                for my $item (@repeat) {
                    next unless ref($item) eq 'ARRAY';
                    my $val = $item->[$sub_idx];
                    next unless defined $val && length($val);
                    $uniq{$val} = 1;
                }
                $record[$t_blk] = %uniq ? join( ",", sort keys %uniq ) : "";
            }
            else {
                $record[$t_blk] = "" if $t_blk < @record;
            }
        }
    }

    if ($has_rep_search) {
        my @pairs = ( ref( $rep_search->[0] ) eq 'ARRAY' ) ? @$rep_search : ($rep_search);
        foreach my $pair (@pairs) {
            next unless ref($pair) eq 'ARRAY' && @$pair >= 2;
            my ( $s_blk, $sub_idx ) = @$pair;
            next unless defined $s_blk && $s_blk =~ /^\d+$/ && $s_blk > 0;
            next unless defined $sub_idx && $sub_idx =~ /^\d+$/;

            if (@repeat) {
                my $joined = join " ",
                  grep { defined $_ && length($_) }
                  map  { ref($_) eq 'ARRAY' ? $_->[$sub_idx] : undef } @repeat;
                if ( length($joined) ) {
                    my %words = $self->get_words( $joined, "write", $tableid );
                    $record[$s_blk] = %words ? join( " ", sort keys %words ) : "";
                }
                else {
                    $record[$s_blk] = "";
                }
            }
            else {
                $record[$s_blk] = "" if $s_blk < @record;
            }
        }
    }

    return @record;
}

# ( $ok, $err ) = $adb->unique_check( $table_path, $table_info, $rid, \@fields, $has_id );
# Validates that any block with valid => "unique" is not already occupied by another record ID.
# ------------------------------------------------
sub unique_check {
    my ( $self, $table_path, $table_info, $rid, $fields, $has_id ) = @_;
    return 1 unless ref($table_info) eq 'HASH' && ref($table_info->{blocks}) eq 'ARRAY';
    return 1 unless ref($fields) eq 'ARRAY' && @$fields;

    my @blocks = @{ $table_info->{blocks} };
    for ( my $i = 0 ; $i < @$fields ; $i++ ) {
        my $blk_idx = $has_id ? $i : ( $i + 1 );
        last if $blk_idx >= @blocks;

        my $b = $blocks[$blk_idx];
        next unless ref($b) eq 'HASH' && defined $b->{valid} && $b->{valid} =~ /unique/i;

        my $val = $fields->[$i];
        next unless defined $val && $val ne '';

        my $unq_path = "${table_path}.unq";
        next unless -e $unq_path || $self->{_db}->{$unq_path};

        my ($existing_rid) = $self->index_get( $unq_path, "$blk_idx:s:$val", 'raw' );

        if ( defined $existing_rid && $existing_rid ne '' && ( !defined $rid || $existing_rid ne $rid ) ) {
            my $b_name = $b->{name} || $b->{id} || "Block $blk_idx";
            return ( 0, "Duplicate unique key '$val' on '$b_name' ($b->{id}) - already registered by record ID: $existing_rid" );
        }
    }
    return 1;
}

# $adb->unique_add( $table_path, $table_info, \@records );
# Registers unique fields into ${table_path}.unq.
# ------------------------------------------------
sub unique_add {
    my ( $self, $table_path, $table_info, $records ) = @_;
    return unless ref($table_info) eq 'HASH' && ref($table_info->{blocks}) eq 'ARRAY';
    return unless ref($records) eq 'ARRAY' && @$records;

    my @blocks = @{ $table_info->{blocks} };
    my @unq_blks = grep { ref($blocks[$_]) eq 'HASH' && defined $blocks[$_]->{valid} && $blocks[$_]->{valid} =~ /unique/i } ( 1 .. $#blocks );
    return unless @unq_blks;

    my $target_table = ( ref($table_info) eq 'HASH' && $table_info->{name} ) ? $table_info->{name} : undef;
    if ( !$target_table ) {
        if ( $table_path =~ m{([^/\\:]+)$} ) {
            $target_table = $1;
        }
        else {
            $target_table = $table_path;
        }
    }

    my %batch_put;
    for my $blk (@unq_blks) {
        foreach my $rec (@$records) {
            my $rid = $rec->[0];
            my $val = $rec->[$blk];
            next unless defined $val && $val ne '';

            $batch_put{"$blk:s:$val"} = $rid;
            $batch_put{"$blk:n:$rid"} = $val;
            $batch_put{"$blk:lastid"} = $rid;
            $self->set_cache( $target_table, "$blk:$val", $rid );
            $self->set_cache( $target_table, "$blk:lastid", $rid );
        }
    }
    return unless %batch_put;

    my $unq_path = "${table_path}.unq";
    my $unq_opened = 0;
    if ( !$self->{_db}->{$unq_path} ) {
        $self->table_write($unq_path);
        $unq_opened = 1;
    }

    $self->index_put( $unq_path, \%batch_put, 'raw' );

    if ($unq_opened) {
        $self->table_close($unq_path);
    }
}

# $adb->unique_del( $table_path, $table_info, \@records );
# Removes entries from ${table_path}.unq upon record deletion.
# ------------------------------------------------
sub unique_del {
    my ( $self, $table_path, $table_info, $records ) = @_;
    return unless ref($table_info) eq 'HASH' && ref($table_info->{blocks}) eq 'ARRAY';
    return unless ref($records) eq 'ARRAY' && @$records;

    my @blocks = @{ $table_info->{blocks} };
    my @unq_blks = grep { ref($blocks[$_]) eq 'HASH' && defined $blocks[$_]->{valid} && $blocks[$_]->{valid} =~ /unique/i } ( 1 .. $#blocks );
    return unless @unq_blks;

    my $unq_path = "${table_path}.unq";
    return unless -e $unq_path || $self->{_db}->{$unq_path};

    my @batch_del;
    for my $blk (@unq_blks) {
        foreach my $rec (@$records) {
            my $rid = $rec->[0];
            my $val = $rec->[$blk];
            next unless defined $val && $val ne '';

            push @batch_del, "$blk:s:$val", "$blk:n:$rid";
        }
    }
    return unless @batch_del;

    my $unq_opened = 0;
    if ( !$self->{_db}->{$unq_path} ) {
        $self->table_write($unq_path);
        $unq_opened = 1;
    }

    $self->index_del( $unq_path, \@batch_del );

    if ($unq_opened) {
        $self->table_close($unq_path);
    }
}

# $adb->unique_modify( $table_path, $table_info, \@pairs );
# Updates ${table_path}.unq when unique field values change.
# ------------------------------------------------
sub unique_modify {
    my ( $self, $table_path, $table_info, $pairs ) = @_;
    return unless ref($table_info) eq 'HASH' && ref($table_info->{blocks}) eq 'ARRAY';
    return unless ref($pairs) eq 'ARRAY' && @$pairs;

    my @blocks = @{ $table_info->{blocks} };
    my @unq_blks = grep { ref($blocks[$_]) eq 'HASH' && defined $blocks[$_]->{valid} && $blocks[$_]->{valid} =~ /unique/i } ( 1 .. $#blocks );
    return unless @unq_blks;

    my ( %batch_put, @batch_del );
    for my $blk (@unq_blks) {
        foreach my $pair (@$pairs) {
            my ( $rid, $old_rec, $new_rec ) = @$pair;
            my $ov = $old_rec->[$blk] // '';
            my $nv = $new_rec->[$blk] // '';
            next if $ov eq $nv;

            if ( $ov ne '' ) {
                push @batch_del, "$blk:s:$ov";
            }
            if ( $nv ne '' ) {
                $batch_put{"$blk:s:$nv"} = $rid;
                $batch_put{"$blk:n:$rid"} = $nv;
                $batch_put{"$blk:lastid"} = $rid;
            }
        }
    }
    return unless %batch_put || @batch_del;

    my $unq_path = "${table_path}.unq";
    my $unq_opened = 0;
    if ( !$self->{_db}->{$unq_path} ) {
        $self->table_write($unq_path);
        $unq_opened = 1;
    }

    $self->index_del( $unq_path, \@batch_del ) if @batch_del;
    $self->index_put( $unq_path, \%batch_put, 'raw' ) if %batch_put;

    if ($unq_opened) {
        $self->table_close($unq_path);
    }
}

# $adb->match_add($table_path, $table_info, \@records);
# $adb->match_del($table_path, $table_info, \@records);
# $adb->match_modify($table_path, $table_info, \@pairs);
# records = [ [$rid, @data...], ... ]
# pairs   = [ [$rid, \@old_rec, \@new_rec], ... ]
# ------------------------------------------------
sub match_add {

    my ( $self, $table_path, $table_info, $records, $tier ) = @_;

    return unless exists $table_info->{match_block};
    return unless ref($records) eq 'ARRAY' && @$records;

    my $pfx = defined $tier && $tier =~ /^[AB]$/i ? uc("$tier") . ":" : "";

    my %acc;
    foreach my $blk ( @{ $table_info->{match_block} } ) {
        foreach my $rec (@$records) {
            my $rid = $rec->[0];
            next unless defined $rec->[$blk] && $rec->[$blk] ne '';
            my @ids = $self->field_to_list( $rec->[$blk], $table_path, $table_info, $blk );
            push @{ $acc{"$pfx$blk:$_"} }, $rid for @ids;
        }
    }

    return unless %acc;
    my $field_path = "${table_path}.fld";
    $self->table_write($field_path) or do {
        $self->transact_error( $field_path, "can't open" );
        return;
    };
    my @all_vals = keys %acc;
    my $existing_map = $self->index_get( $field_path, \@all_vals, 'raw' );

    my %batch_put;
    foreach my $k (@all_vals) {
        my $raw_buf = $existing_map->{$k} // '';
        $batch_put{$k} = $self->bin_add( $raw_buf, $acc{$k} );
    }
    $self->index_put( $field_path, \%batch_put, "bin" );
    $self->table_close($field_path);
}

sub match_del {

    my ( $self, $table_path, $table_info, $records, $tier ) = @_;

    return unless exists $table_info->{match_block};
    return unless ref($records) eq 'ARRAY' && @$records;

    my @tiers = ref($tier) eq 'ARRAY' ? @$tier : ( defined $tier && length($tier) ? ($tier) : (undef) );

    my %acc;
    foreach my $blk ( @{ $table_info->{match_block} } ) {
        foreach my $rec (@$records) {
            my $rid = $rec->[0];
            next unless defined $rec->[$blk] && $rec->[$blk] ne '';
            my @ids = $self->field_to_list( $rec->[$blk], $table_path, $table_info, $blk );
            for my $t (@tiers) {
                my $pfx = defined $t && $t =~ /^[AB]$/i ? uc("$t") . ":" : "";
                push @{ $acc{"$pfx$blk:$_"} }, $rid for @ids;
            }
        }
    }

    return unless %acc;
    my $field_path = "${table_path}.fld";
    return unless -e $field_path;
    $self->table_write($field_path) or do {
        $self->transact_error( $field_path, "can't open" );
        return;
    };
    my @all_vals = keys %acc;
    my $existing_map = $self->index_get( $field_path, \@all_vals, 'raw' );
    my ( %batch_put, @batch_del );
    foreach my $k (@all_vals) {
        my $raw_buf = $existing_map->{$k} // '';
        my $updated = $self->bin_punch( $raw_buf, $acc{$k} );
        if ( length($updated) >= 8 ) {
            $batch_put{$k} = $updated;
        }
        else {
            push @batch_del, $k;
        }
    }
    $self->index_put( $field_path, \%batch_put, "bin" ) if %batch_put;
    $self->index_del( $field_path, \@batch_del ) if @batch_del;
    $self->table_close($field_path);
}

sub match_modify {

    my ( $self, $table_path, $table_info, $pairs, $tier ) = @_;

    return unless exists $table_info->{match_block};
    return unless ref($pairs) eq 'ARRAY' && @$pairs;

    my $pfx = defined $tier && $tier =~ /^[AB]$/i ? uc("$tier") . ":" : "";

    my ( %del_acc, %add_acc );
    foreach my $blk ( @{ $table_info->{match_block} } ) {
        foreach my $pair (@$pairs) {
            my ( $rid, $old_rec, $new_rec ) = @$pair;
            my $ov = $old_rec->[$blk] // '';
            my $nv = $new_rec->[$blk] // '';
            next if $ov eq $nv;

            my %old_vals = map { $_ => 1 } $self->field_to_list( $ov, $table_path, $table_info, $blk );
            my %new_vals = map { $_ => 1 } $self->field_to_list( $nv, $table_path, $table_info, $blk );

            # Only remove from values that were removed
            foreach my $v ( keys %old_vals ) {
                push @{ $del_acc{"$pfx$blk:$v"} }, $rid unless $new_vals{$v};
            }
            # Only add to values that are newly added
            foreach my $v ( keys %new_vals ) {
                push @{ $add_acc{"$pfx$blk:$v"} }, $rid unless $old_vals{$v};
            }
        }
    }

    return unless %del_acc || %add_acc;
    my $field_path = "${table_path}.fld";
    $self->table_write($field_path) or do {
        $self->transact_error( $field_path, "can't open" );
        return;
    };
    my %all_vals = map { $_ => 1 } ( keys %del_acc, keys %add_acc );
    my @key_list = keys %all_vals;
    my $existing_map = $self->index_get( $field_path, \@key_list, 'raw' );
    my ( %batch_put, @batch_del );

    foreach my $k (@key_list) {
        $k or next;
        my $raw_buf = $existing_map->{$k} // '';
        if ( $del_acc{$k} ) {
            $raw_buf = $self->bin_punch( $raw_buf, $del_acc{$k} );
        }
        if ( $add_acc{$k} ) {
            $raw_buf = $self->bin_add( $raw_buf, $add_acc{$k} );
        }
        if ( length($raw_buf) >= 8 ) {
            $batch_put{$k} = $raw_buf;
        }
        else {
            push @batch_del, $k;
        }
    }
    $self->index_put( $field_path, \%batch_put, "bin" ) if %batch_put;
    $self->index_del( $field_path, \@batch_del ) if @batch_del;
    $self->table_close($field_path);
}

sub _resolve_rdbm_val {
    my ( $val, $rdbm_map, $disp ) = @_;
    return '' unless defined $val && $val ne '';
    return $val unless $rdbm_map;
    if ( index($val, ',') < 0 && index($val, ';') < 0 ) {
        my $tr = $rdbm_map->{$val};
        return $tr ? ( $tr->[$disp] // '' ) : '';
    }
    my @parts;
    for my $sid ( split /[,;]/, $val ) {
        $sid =~ s/^\s+|\s+$//g if index($sid, ' ') >= 0;
        if ( my $tr = $rdbm_map->{$sid} ) {
            my $name = $tr->[$disp];
            push @parts, $name if defined $name && length($name);
        }
    }
    return join( ' ', @parts );
}

sub search_add {

    my ( $self, $table_path, $table_info, $tableid, $records, $tier ) = @_;

    return unless exists $table_info->{search_block};
    return unless ref($records) eq 'ARRAY' && @$records;

    my $pfx = defined $tier && $tier =~ /^[AB]$/i ? uc("$tier") . ":" : "";

    # 1. Identify RDBM blocks and prepare pre-fetch
    my %rdbm_blocks;
    foreach my $blk ( @{ $table_info->{search_block} } ) {
        my ( $real_blk, $src_table, $src_display ) =
            ref($blk) eq 'ARRAY' ? ( $blk->[0], $blk->[1], $blk->[2] )
                                 : ( $blk,       undef,     undef      );

        if ( !$src_table ) {
            ( $src_table, $src_display ) = $self->rdbm_target( $table_info, $real_blk );
        }
        if ( $src_table ) {
            $src_display //= 1;
            $rdbm_blocks{$real_blk} = { table => $src_table, display => $src_display };
        }
    }

    # 2. Collect unique foreign IDs across all records
    my ( %foreign_ids, %rdbm_recs );
    if ( %rdbm_blocks ) {
        for my $rec (@$records) {
            for my $real_blk ( keys %rdbm_blocks ) {
                my $val = $rec->[$real_blk];
                next unless defined $val && $val ne '';
                my $target_table = $rdbm_blocks{$real_blk}->{table};
                for my $id ( split /[,;]/, $val ) {
                    $id =~ s/^\s+|\s+$//g;
                    $foreign_ids{$target_table}->{$id} = 1 if $id =~ /^\d+$/;
                }
            }
        }
        for my $target_table ( keys %foreign_ids ) {
            my @ids = keys %{ $foreign_ids{$target_table} };
            next unless @ids;
            my @target_records = $self->read_list( $target_table, \@ids );
            $rdbm_recs{$target_table} = { map { $_->[0] => $_ } @target_records };
        }
    }

    # 3. Tokenize words with in-memory lookup
    my %word_acc;
    foreach my $blk ( @{ $table_info->{search_block} } ) {
        my $real_blk  = ref($blk) eq 'ARRAY' ? $blk->[0] : $blk;
        my $rdbm_info = $rdbm_blocks{$real_blk};
        my $blk_pfx   = "$pfx$real_blk:";
        my $rdbm_map  = $rdbm_info ? $rdbm_recs{ $rdbm_info->{table} } : undef;
        my $disp      = $rdbm_info ? $rdbm_info->{display} : 1;

        foreach my $rec (@$records) {
            my $rid = $rec->[0];
            my $val = _resolve_rdbm_val( $rec->[$real_blk], $rdbm_map, $disp );
            next unless length($val);

            my $words = $self->get_words( $val, "write", $tableid );
            push @{ $word_acc{"$blk_pfx$_"} }, $rid for keys %$words;
        }
    }

    return unless %word_acc;
    my $search_path = "${table_path}.src";
    $self->table_write($search_path) or do {
        $self->transact_error( $search_path, "can't open" );
        return;
    };
    my @all_words = grep { length } keys %word_acc;
    my $existing_map = $self->index_get( $search_path, \@all_words, 'raw' );

    my %batch_put;
    foreach my $k (@all_words) {
        my $raw_buf = $existing_map->{$k} // '';
        $batch_put{$k} = $self->bin_add( $raw_buf, $word_acc{$k} );
    }
    $self->index_put( $search_path, \%batch_put, "bin" );
    $self->table_close($search_path);
}

sub search_del {

    my ( $self, $table_path, $table_info, $tableid, $records, $tier ) = @_;

    return unless exists $table_info->{search_block};
    return unless ref($records) eq 'ARRAY' && @$records;

    my @tiers = ref($tier) eq 'ARRAY' ? @$tier : ( defined $tier && length($tier) ? ($tier) : (undef) );

    # 1. Identify RDBM blocks and prepare pre-fetch
    my %rdbm_blocks;
    foreach my $blk ( @{ $table_info->{search_block} } ) {
        my ( $real_blk, $src_table, $src_display ) =
            ref($blk) eq 'ARRAY' ? ( $blk->[0], $blk->[1], $blk->[2] )
                                 : ( $blk,       undef,     undef      );

        if ( !$src_table ) {
            ( $src_table, $src_display ) = $self->rdbm_target( $table_info, $real_blk );
        }
        if ( $src_table ) {
            $src_display //= 1;
            $rdbm_blocks{$real_blk} = { table => $src_table, display => $src_display };
        }
    }

    # 2. Collect unique foreign IDs across all records
    my ( %foreign_ids, %rdbm_recs );
    if ( %rdbm_blocks ) {
        for my $rec (@$records) {
            for my $real_blk ( keys %rdbm_blocks ) {
                my $val = $rec->[$real_blk];
                next unless defined $val && $val ne '';
                my $target_table = $rdbm_blocks{$real_blk}->{table};
                for my $id ( split /[,;]/, $val ) {
                    $id =~ s/^\s+|\s+$//g;
                    $foreign_ids{$target_table}->{$id} = 1 if $id =~ /^\d+$/;
                }
            }
        }
        for my $target_table ( keys %foreign_ids ) {
            my @ids = keys %{ $foreign_ids{$target_table} };
            next unless @ids;
            my @target_records = $self->read_list( $target_table, \@ids );
            $rdbm_recs{$target_table} = { map { $_->[0] => $_ } @target_records };
        }
    }

    # 3. Tokenize words with in-memory lookup
    my %word_acc;
    my @tier_pfxs = map { defined $_ && $_ =~ /^[AB]$/i ? uc("$_") . ":" : "" } @tiers;
    foreach my $blk ( @{ $table_info->{search_block} } ) {
        my $real_blk  = ref($blk) eq 'ARRAY' ? $blk->[0] : $blk;
        my $rdbm_info = $rdbm_blocks{$real_blk};
        my $rdbm_map  = $rdbm_info ? $rdbm_recs{ $rdbm_info->{table} } : undef;
        my $disp      = $rdbm_info ? $rdbm_info->{display} : 1;

        foreach my $rec (@$records) {
            my $rid = $rec->[0];
            my $val = _resolve_rdbm_val( $rec->[$real_blk], $rdbm_map, $disp );
            next unless length($val);
            my $words = $self->get_words( $val, "write", $tableid );
            for my $tp (@tier_pfxs) {
                my $blk_pfx = "$tp$real_blk:";
                push @{ $word_acc{"$blk_pfx$_"} }, $rid for keys %$words;
            }
        }
    }

    return unless %word_acc;
    my $search_path = "${table_path}.src";
    return unless -e $search_path;

    $self->table_write($search_path) or do {
        $self->transact_error( $search_path, "can't open" );
        return;
    };
    my @all_words = grep { length } keys %word_acc;
    my $existing_map = $self->index_get( $search_path, \@all_words, 'raw' );
    my ( %batch_put, @batch_del );
    foreach my $k (@all_words) {
        my $raw_buf = $existing_map->{$k} // '';
        my $updated = $self->bin_punch( $raw_buf, $word_acc{$k} );
        if ( length($updated) >= 8 ) {
            $batch_put{$k} = $updated;
        }
        else {
            push @batch_del, $k;
        }
    }
    $self->index_put( $search_path, \%batch_put, "bin" ) if %batch_put;
    $self->index_del( $search_path, \@batch_del ) if @batch_del;
    $self->table_close($search_path);
}

sub search_modify {

    my ( $self, $table_path, $table_info, $tableid, $pairs, $tier ) = @_;

    return unless exists $table_info->{search_block};
    return unless ref($pairs) eq 'ARRAY' && @$pairs;

    my $pfx = defined $tier && $tier =~ /^[AB]$/i ? uc("$tier") . ":" : "";

    # 1. Identify RDBM blocks
    my %rdbm_blocks;
    foreach my $blk ( @{ $table_info->{search_block} } ) {
        my ( $real_blk, $src_table, $src_display ) =
            ref($blk) eq 'ARRAY' ? ( $blk->[0], $blk->[1], $blk->[2] )
                                 : ( $blk,       undef,     undef      );

        if ( !$src_table ) {
            ( $src_table, $src_display ) = $self->rdbm_target( $table_info, $real_blk );
        }
        if ( $src_table ) {
            $src_display //= 1;
            $rdbm_blocks{$real_blk} = { table => $src_table, display => $src_display };
        }
    }

    # 2. Collect unique foreign IDs only for changed blocks
    my ( %foreign_ids, %rdbm_recs );
    if ( %rdbm_blocks ) {
        for my $pair (@$pairs) {
            my ( undef, $old_rec, $new_rec ) = @$pair;
            for my $real_blk ( keys %rdbm_blocks ) {
                my $ov = ( ref($old_rec) eq 'ARRAY' && defined $old_rec->[$real_blk] ) ? $old_rec->[$real_blk] : '';
                my $nv = ( ref($new_rec) eq 'ARRAY' && defined $new_rec->[$real_blk] ) ? $new_rec->[$real_blk] : '';
                next if $ov eq $nv;
                my $target_table = $rdbm_blocks{$real_blk}->{table};
                for my $val ( $ov, $nv ) {
                    next unless length($val);
                    for my $id ( split /[,;]/, $val ) {
                        $id =~ s/^\s+|\s+$//g if index($id, ' ') >= 0;
                        $foreign_ids{$target_table}->{$id} = 1 if $id =~ /^\d+$/;
                    }
                }
            }
        }
        for my $target_table ( keys %foreign_ids ) {
            my @ids = keys %{ $foreign_ids{$target_table} };
            next unless @ids;
            my @target_records = $self->read_list( $target_table, \@ids );
            $rdbm_recs{$target_table} = { map { $_->[0] => $_ } @target_records };
        }
    }

    my ( %del_acc, %add_acc );

    foreach my $blk ( @{ $table_info->{search_block} } ) {
        my $real_blk  = ref($blk) eq 'ARRAY' ? $blk->[0] : $blk;
        my $rdbm_info = $rdbm_blocks{$real_blk};
        my $rdbm_map  = $rdbm_info ? $rdbm_recs{ $rdbm_info->{table} } : undef;
        my $disp      = $rdbm_info ? $rdbm_info->{display} : 1;
        my $blk_pfx   = "$pfx$real_blk:";

        foreach my $pair (@$pairs) {
            my ( $rid, $old_rec, $new_rec ) = @$pair;
            my $old_raw = defined $old_rec->[$real_blk] ? $old_rec->[$real_blk] : '';
            my $new_raw = defined $new_rec->[$real_blk] ? $new_rec->[$real_blk] : '';
            next if $old_raw eq $new_raw;

            my $old_val = _resolve_rdbm_val( $old_raw, $rdbm_map, $disp );
            my $new_val = _resolve_rdbm_val( $new_raw, $rdbm_map, $disp );
            next if $old_val eq $new_val;

            my $old_words = length($old_val) ? $self->get_words( $old_val, "write", $tableid ) : {};
            my $new_words = length($new_val) ? $self->get_words( $new_val, "write", $tableid ) : {};

            for my $w ( keys %$old_words ) {
                push @{ $del_acc{"$blk_pfx$w"} }, $rid unless exists $new_words->{$w};
            }
            for my $w ( keys %$new_words ) {
                push @{ $add_acc{"$blk_pfx$w"} }, $rid unless exists $old_words->{$w};
            }
        }
    }

    return unless %del_acc || %add_acc;
    my $search_path = "${table_path}.src";
    $self->table_write($search_path) or do {
        $self->transact_error( $search_path, "can't open" );
        return;
    };

    my %all_words = map { $_ => 1 } ( keys %del_acc, keys %add_acc );
    my @key_list = keys %all_words;
    my $existing_map = $self->index_get( $search_path, \@key_list, 'raw' );
    my ( %batch_put, @batch_del );

    foreach my $k (@key_list) {
        $k or next;
        my $raw_buf = $existing_map->{$k} // '';
        if ( $del_acc{$k} ) {
            $raw_buf = $self->bin_punch( $raw_buf, $del_acc{$k} );
        }
        if ( $add_acc{$k} ) {
            $raw_buf = $self->bin_add( $raw_buf, $add_acc{$k} );
        }
        if ( length($raw_buf) >= 8 ) {
            $batch_put{$k} = $raw_buf;
        }
        else {
            push @batch_del, $k;
        }
    }
    $self->index_put( [ $search_path, $tableid ], \%batch_put, "bin" ) if %batch_put;
    $self->index_del( [ $search_path, $tableid ], \@batch_del ) if @batch_del;
    $self->table_close($search_path);
}

# Appends new rid(s) to .inx file: updates keys, count, lastid.
# $new_rids = \@ids; $tableid is used for cache update.
# ------------------------------------------------
sub records_add {

    my ( $self, $table_path, $table_info, $tableid, $new_rids, $tier ) = @_;

    return unless exists $table_info->{record_index};
    return unless ref($new_rids) eq 'ARRAY' && @$new_rids;

    my @clean_rids = grep { defined $_ && $_ > 0 } @$new_rids;
    return unless @clean_rids;
    $new_rids = \@clean_rids;

    my $pfx = defined $tier && $tier =~ /^[AB]$/i ? uc("$tier") . ":" : "";
    my $key_name   = "${pfx}keys";
    my $count_name = "${pfx}count";

    my $index_path = "$table_path.inx";
    my $idx_handle = $self->table_write($index_path);
    if ($idx_handle) {
        my $count;
        if (!$pfx) {
            my ($lastid) = $self->index_get( $index_path, "lastid", "raw" );
            $lastid //= 0;

            # Fast-path O(1) Binary Append:
            # If all new_rids are numeric, strictly ascending, and greater than current lastid,
            # they are guaranteed not to exist in the table.
            # Append them directly to the binary buffer without unpacking or deduplicating.
            my $can_append = 1;
            my $prev = $lastid;
            for my $id (@$new_rids) {
                unless ( defined $id && $id > $prev ) {
                    $can_append = 0;
                    last;
                }
                $prev = $id;
            }

            my $target = defined $tableid ? [ $index_path, $tableid ] : $index_path;
            if ($can_append) {
                my ($raw_keys) = $self->index_get( $index_path, "keys", "raw" );
                $raw_keys //= '';
                my $new_packed = $self->bin_encode($new_rids);
                my $updated_keys = $raw_keys . $new_packed;
                $self->index_put( $target, "keys", $updated_keys, "bin" );
                $count = int( bytes::length($updated_keys) / 8 );
                $lastid = $prev;
                $self->index_put( $target, "lastid", $lastid, "raw" );
                $self->index_put( $target, "count",  $count,  "raw" );
            }
            else {
                # Non-sequential IDs (e.g. hole-filling or manual IDs): binary add and sort
                my ($raw_keys) = $self->index_get( $index_path, "keys", "raw" );
                $raw_keys //= '';
                $raw_keys = $self->bin_add( $raw_keys, $new_rids );
                $raw_keys = $self->bin_sort( $raw_keys );
                $count = int( length($raw_keys) / 8 );
                $self->index_put( $target, "keys",  $raw_keys, "bin" );
                $self->index_put( $target, "count", $count,    "raw" );
                my @nums = sort { $b <=> $a } grep { defined $_ && $_ > 0 } @$new_rids;
                if ( @nums && $nums[0] > $lastid ) {
                    $self->index_put( $target, "lastid", $nums[0], "raw" );
                    $lastid = $nums[0];
                }
            }
            $self->table_close($index_path);

            if ($tableid) {
                $self->set_cache( $tableid, 'count',  $count );
                $self->set_cache( $tableid, 'lastid', $lastid );
                $self->set_cache( $tableid, 'keys',   undef );
            }
        }
        else {
            # Tiered stream (A or B)
            my ($raw_keys) = $self->index_get( $index_path, $key_name, "raw" );
            $raw_keys //= '';
            $raw_keys = $self->bin_add( $raw_keys, $new_rids );
            $raw_keys = $self->bin_sort( $raw_keys );
            $count = int( length($raw_keys) / 8 );
            $self->index_put( $index_path, $key_name,   $raw_keys, "bin" );
            $self->index_put( $index_path, $count_name, $count,    "raw" );
            $self->table_close($index_path);
        }
    }

    if (!$pfx && $tableid) {
        my @nums = sort { $b <=> $a } grep { defined $_ && $_ > 0 } @$new_rids;
        if (@nums) {
            my ($cached_lastid) = $self->get_cache( $tableid, "lastid" );
            $cached_lastid //= 0;
            if ( $nums[0] > $cached_lastid ) {
                $self->set_cache( $tableid, "lastid", $nums[0] );
            }
        }
        $self->set_cache( $tableid, "keys", undef );
    }
}

sub records_del {

    my ( $self, $table_path, $table_info, $del_rids, $tableid, $tier ) = @_;

    return unless exists $table_info->{record_index};
    return unless ref($del_rids) eq 'ARRAY' && @$del_rids;

    my @clean_dels = grep { defined $_ && $_ > 0 } @$del_rids;
    return unless @clean_dels;
    $del_rids = \@clean_dels;

    my $index_path = "$table_path.inx";
    return unless -e $index_path && $self->table_write($index_path);

    my @tiers = ref($tier) eq 'ARRAY' ? @$tier : ( defined $tier && length($tier) ? ($tier) : (undef) );

    for my $t (@tiers) {
        my $pfx = defined $t && $t =~ /^[AB]$/i ? uc("$t") . ":" : "";
        my $key_name   = "${pfx}keys";
        my $count_name = "${pfx}count";

        my ($raw_keys) = $self->index_get( $index_path, $key_name, "raw" );
        my $count = 0;
        if ( defined $raw_keys && length($raw_keys) > 0 ) {
            my $orig_len = length($raw_keys);
            $raw_keys = $self->bin_punch( $raw_keys, $del_rids );
            $count = int( length($raw_keys) / 8 );
            if ( length($raw_keys) != $orig_len ) {
                my $target = defined $tableid ? [ $index_path, $tableid ] : $index_path;
                if ($count > 0) {
                    $self->index_put( $target, $key_name,   $raw_keys, "bin" );
                    $self->index_put( $target, $count_name, $count,    "raw" );
                }
                else {
                    $self->index_del( $target, $key_name );
                    $self->index_put( $target, $count_name, 0, "raw" );
                }
                if (!$pfx && $tableid) {
                    $self->set_cache( $tableid, 'count', $count );
                    $self->set_cache( $tableid, 'keys',  undef );
                }
            }
        }
    }
    $self->table_close($index_path);
}

# ------------------------------------------------
# URL Slug Lifecycle Methods (.slg)
# ------------------------------------------------

sub _build_slug {
    my ( $self, $table_info, $record ) = @_;

    return '' unless ref($table_info) eq 'HASH' && $table_info->{slug_block};
    return '' unless ref($record) eq 'ARRAY';

    $self->{slug_max_len} ||= 64;

    my $rw_link = '';
    my $fields = [ @{$record} ];
    my $slug_blocks = ref($table_info->{slug_block}) eq 'ARRAY' ? $table_info->{slug_block} : [ $table_info->{slug_block} ];

    for my $i ( @$slug_blocks ) {
        $fields->[$i] =~ s/[;,].*// if defined $fields->[$i];
        my $blok = $table_info->{blocks}->[$i] || {};
        if ( defined $blok->{rdbm} && ref( $blok->{rdbm} ) ne 'HASH' && $blok->{rdbm} =~ /([\w]+)[;:,]([\d]+)/ ) {
            $blok->{rdbm} = { table => $1, display => $2 };
        }
        if ( ref( $blok->{rdbm} ) eq 'HASH' && $blok->{rdbm}{table} ) {
            my ( $rdbm_table, $rdbm_blok ) = ( $blok->{rdbm}{table}, $blok->{rdbm}{display} // 2 );
            my $rdbm_id = $fields->[$i];
            if ( defined $rdbm_id && length $rdbm_id ) {
                if ( !exists $self->{_rdbm_memo}{$rdbm_table}{$rdbm_id} ) {
                    my @recs = $self->get_cache( $rdbm_table, $rdbm_id );
                    if ( !@recs ) {
                        my $r_path = $self->table_path($rdbm_table) . "." . ( $self->{db_ext} || 'db' );
                        @recs = $self->table_readid( $r_path, $rdbm_id );
                        $self->set_cache( $rdbm_table, $rdbm_id, \@recs ) if @recs;
                    }
                    $self->{_rdbm_memo}{$rdbm_table}{$rdbm_id} = ( @recs && defined $recs[$rdbm_blok] ) ? $recs[$rdbm_blok] : '';
                }
                my $resolved = $self->{_rdbm_memo}{$rdbm_table}{$rdbm_id};
                $fields->[$i] = $resolved if length $resolved;
            }
            else {
                my $rdbm_info = $self->table_info($rdbm_table);
                $fields->[$i] = $rdbm_info->{name} if $rdbm_info;
            }
        }

        # ascii and cleaned representation
        $fields->[$i] = lc( $self->to_ascii( $fields->[$i] ) );
        $fields->[$i] =~ s/[^a-z0-9]+/-/g;
        if ( length( $fields->[$i] ) > $self->{slug_max_len} ) {
            $fields->[$i] = substr( $fields->[$i], 0, $self->{slug_max_len} );
        }
        $fields->[$i] =~ s/^\-|\-$//;
        $fields->[$i] or next;
        $rw_link and $rw_link .= "/";
        $rw_link .= $fields->[$i];
    }

    return $rw_link;
}

# $adb->slug_add( $table_path, $table_info, $tableid, \@records );
# ------------------------------------------------
sub slug_add {
    my ( $self, $table_path, $table_info, $tableid, $records ) = @_;

    return unless ref($table_info) eq 'HASH' && $table_info->{slug_block};
    return unless ref($records) eq 'ARRAY' && @$records;

    $tableid //= $table_info->{name};
    if ( !$tableid && defined $table_path ) {
        ($tableid) = $table_path =~ m{([^/\\:]+)$};
    }

    my @recs = ref( $records->[0] ) eq 'ARRAY' ? @$records : ($records);

    my @staged;
    my @keys_to_fetch;
    for my $rec (@recs) {
        next unless ref($rec) eq 'ARRAY' && @$rec;
        my $rid = $rec->[0];
        next unless defined $rid && $rid ne '';
        my $slug = $self->_build_slug( $table_info, $rec );
        next unless defined $slug && length $slug;
        push @staged, [ $rec, $slug ];
        push @keys_to_fetch, "1:$slug";
    }
    return unless @staged;

    my $slg_path = "${table_path}.slg";
    my $opened   = 0;
    if ( !$self->{_db}->{$slg_path} ) {
        $self->table_write($slg_path) or do {
            $self->transact_error( $slg_path, "cannot open" );
            return;
        };
        $opened = 1;
    }

    my $existing = @keys_to_fetch ? $self->recs_get( $slg_path, @keys_to_fetch ) : {};
    my %batch_claimed;
    my @to_put;

    for my $item (@staged) {
        my ( $rec, $slug ) = @$item;
        my $rid = $rec->[0];

        my $existing_rid = $batch_claimed{"1:$slug"} // $existing->{"1:$slug"};
        if ( defined $existing_rid && "$existing_rid" ne "$rid" ) {
            $slug .= "-$rid";
        }
        $batch_claimed{"1:$slug"} = $rid;

        push @to_put, [ "1:$slug", $rid ], [ "0:$rid", $slug ];
    }

    $self->recs_put( [ $slg_path, $tableid ], @to_put ) if @to_put;

    if ($opened) {
        $self->table_close($slg_path);
    }

    return 1;
}

# $adb->slug_del( $table_path, $table_info, $tableid, \@records_or_rids );
# ------------------------------------------------
sub slug_del {
    my ( $self, $table_path, $table_info, $tableid, $items ) = @_;

    return unless ref($table_info) eq 'HASH' && $table_info->{slug_block};
    return unless ref($items) eq 'ARRAY' && @$items;

    $tableid //= $table_info->{name};
    if ( !$tableid && defined $table_path ) {
        ($tableid) = $table_path =~ m{([^/\\:]+)$};
    }

    my @rids;
    for my $it (@$items) {
        if ( ref($it) eq 'ARRAY' ) {
            push @rids, $it->[0] if defined $it->[0] && $it->[0] ne '';
        }
        elsif ( defined $it && $it ne '' ) {
            push @rids, $it;
        }
    }
    return unless @rids;

    my $slg_path = "${table_path}.slg";
    return unless -e $slg_path || $self->{_db}->{$slg_path};

    my $opened = 0;
    if ( !$self->{_db}->{$slg_path} ) {
        $self->table_write($slg_path) or do {
            $self->transact_error( $slg_path, "cannot open" );
            return;
        };
        $opened = 1;
    }

    my @zero_keys = map { "0:$_" } @rids;
    my $slug_vals = $self->recs_get( $slg_path, @zero_keys );

    my @to_del;
    for my $rid (@rids) {
        push @to_del, "0:$rid";
        my $slug = $slug_vals->{"0:$rid"};
        push @to_del, "1:$slug" if defined $slug && length $slug;
    }

    $self->recs_del( [ $slg_path, $tableid ], @to_del ) if @to_del;

    if ($opened) {
        $self->table_close($slg_path);
    }

    return 1;
}

# $adb->slug_modify( $table_path, $table_info, $tableid, \@pairs );
# ------------------------------------------------
sub slug_modify {
    my ( $self, $table_path, $table_info, $tableid, $pairs ) = @_;

    return unless ref($table_info) eq 'HASH' && $table_info->{slug_block};
    return unless ref($pairs) eq 'ARRAY' && @$pairs;

    $tableid //= $table_info->{name};
    if ( !$tableid && defined $table_path ) {
        ($tableid) = $table_path =~ m{([^/\\:]+)$};
    }

    my $slug_blocks = ref($table_info->{slug_block}) eq 'ARRAY' ? $table_info->{slug_block} : [ $table_info->{slug_block} ];
    my @changed_pairs;
    for my $pair (@$pairs) {
        my ( $rid, $old_rec, $new_rec ) = @$pair;
        next unless defined $rid && $rid ne '';
        next unless ref($new_rec) eq 'ARRAY';

        my $changed = 0;
        if ( ref($old_rec) eq 'ARRAY' && @$old_rec ) {
            for my $sb (@$slug_blocks) {
                my $ov = $old_rec->[$sb] // '';
                my $nv = $new_rec->[$sb] // '';
                if ( $ov ne $nv ) {
                    $changed = 1;
                    last;
                }
            }
        }
        else {
            $changed = 1;
        }
        push @changed_pairs, $pair if $changed;
    }
    return unless @changed_pairs;

    my $slg_path = "${table_path}.slg";
    my $opened   = 0;
    if ( !$self->{_db}->{$slg_path} ) {
        $self->table_write($slg_path) or do {
            $self->transact_error( $slg_path, "cannot open" );
            return;
        };
        $opened = 1;
    }

    my @zero_keys = map { "0:" . $_->[0] } @changed_pairs;
    my $old_slug_map = $self->recs_get( $slg_path, @zero_keys );

    my @to_del;
    my @to_put;
    my %batch_claimed;

    for my $pair (@changed_pairs) {
        my ( $rid, $old_rec, $new_rec ) = @$pair;
        my $old_slug = $old_slug_map->{"0:$rid"};
        my $new_slug = $self->_build_slug( $table_info, $new_rec );
        next unless defined $new_slug && length $new_slug;

        my $existing_rid = $batch_claimed{"1:$new_slug"};
        if ( !defined $existing_rid ) {
            my $got = $self->recs_get( $slg_path, "1:$new_slug" );
            $existing_rid = $got->{"1:$new_slug"};
        }
        if ( defined $existing_rid && "$existing_rid" ne "$rid" ) {
            $new_slug .= "-$rid";
        }
        $batch_claimed{"1:$new_slug"} = $rid;

        if ( defined $old_slug && length $old_slug && $old_slug ne $new_slug ) {
            push @to_del, "1:$old_slug";
        }

        push @to_put, [ "1:$new_slug", $rid ], [ "0:$rid", $new_slug ];
    }

    $self->recs_del( [ $slg_path, $tableid ], @to_del ) if @to_del;
    $self->recs_put( [ $slg_path, $tableid ], @to_put ) if @to_put;

    if ($opened) {
        $self->table_close($slg_path);
    }

    return 1;
}

# my $rw_link = $adb->set_slug($table, $record);
# my $rw_link = $adb->set_slug($table, $record, 1);
# ------------------------------------------------
sub set_slug {

    my ( $self, $table, $record, $write, $alt_path ) = @_;

    $table or return;
    (defined $record && ref($record) eq "ARRAY") or return;
    my $table_info = ref($table) eq 'HASH' ? $table : $self->table_info($table);
    $table_info->{slug_block} or return;

    my $table_path = $alt_path // ( ref($table) eq 'HASH' ? ( $table_info->{path} // $self->table_path($table_info->{name}) ) : $self->table_path($table) );
    my $tableid    = ref($table) eq 'HASH' ? $table_info->{name} : $table;

    my $rw_link = $self->_build_slug( $table_info, $record );

    if ($write) {
        $self->slug_add( $table_path, $table_info, $tableid, [ $record ] );
        my $rid = $record->[0];
        my $slg_path = "${table_path}.slg";
        if ( defined $rid && -e $slg_path ) {
            if ( $self->table_read($slg_path) ) {
                my $val = $self->recs_get( $slg_path, "0:$rid" )->{"0:$rid"};
                $rw_link = $val if defined $val;
                # Keep read handle open for the request lifecycle; close_all() closes at request end.
                # $self->table_close($slg_path);
            }
        }
    }

    return $rw_link;
}

# my ($links) = $adb->get_slug($table, 0, @records_ids);
# my ($links) = $adb->get_slug($table, 1, @records_ids);
# ------------------------------------------------
sub get_slug {

    my ( $self, $table, $type, @records ) = @_;

    my $links = {};

    # verifications
    $table or return {};
    scalar @records or return {};
    $type //= 0;

    # To get slug value, first the table_path
    my $table_info = $self->table_info($table);
    return {} unless $table_info && $table_info->{slug_block};

    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // 0 ) : 0;
    if ($use_ramdisk) {
        $self->ramdisk_ensure($table);
    }
    my $table_path = $use_ramdisk ? $self->ramdisk_path($table) : $self->table_path($table);

    my $unified_slg = "${table_path}.slg";
    if ( -e $unified_slg ) {
        $self->table_read($unified_slg) or return {};
        my @rids = map {
            my $rid = ref($_) eq "ARRAY" ? $_->[0] : $_;
            $rid =~ s/^\///;
            $rid =~ s/\/$//;
            $rid;
        } @records;
        my @prefixed_keys = map { "$type:$_" } @rids;
        my $vals = $self->recs_get( $unified_slg, @prefixed_keys );
        for my $rid (@rids) {
            $links->{$rid} = $vals->{"$type:$rid"};
        }
        # Keep read handle open for the request lifecycle; close_all() closes at request end.
        # $self->table_close($unified_slg);
    }

    return $links;
}

# ------------------------------------------------
# Sorting Index Lifecycle Methods (.inx)
# ------------------------------------------------

sub sort_add {
    my ( $self, $table_path, $table_info, $records, $tier ) = @_;

    return unless exists $table_info->{sort_block};
    return unless ref($records) eq 'ARRAY' && @$records;

    my $pfx = defined $tier && $tier =~ /^[AB]$/i ? uc("$tier") . ":" : "";

    my ($tableid) = ( $table_path =~ /([^\\\/]+)$/ );
    my $index_path = "${table_path}.inx";

    $self->flock_open( $tableid, "write", "records" );
    unless ( $self->table_write($index_path) ) {
        $self->flock_close( $tableid, "records" );
        return;
    }

    foreach my $cfg ( @{ $table_info->{sort_block} } ) {
        my ( $blk, $type, $len );
        if ( ref($cfg) eq 'HASH' ) {
            $blk  = $cfg->{blk} // $cfg->{block} // 0;
            $type = $cfg->{type};
            $len  = $cfg->{len} // 8;
        }
        else {
            $blk  = $cfg;
            $type = undef;
            $len  = 8;
        }
        $blk = $self->resolve_block_idx( $tableid, $blk ) if $tableid;

        # Resolve type from schema blocks if not explicitly set
        if ( ( !defined $type || $type eq '' || $type eq 'auto' ) && $table_info->{blocks} ) {
            if ( ref($table_info->{blocks}) eq 'ARRAY' && ref($table_info->{blocks}[$blk]) eq 'HASH' ) {
                $type = $table_info->{blocks}[$blk]{type};
            }
        }
        $type ||= 'string';

        my $sort_key_name = "$pfx$blk:keys";
        my ( undef, @keys ) = $self->index_get( $index_path, $sort_key_name, "ids" );
        my %map;
        if (@keys) {
            my @norm_keys = map { "$pfx$blk:$_" } @keys;
            my $norm_map = $self->index_get( $index_path, \@norm_keys, "raw" );
            if ($norm_map) {
                for my $k (@keys) {
                    my $v = $norm_map->{"$pfx$blk:$k"};
                    $map{$k} = $v if defined $v;
                }
            }
        }

        my %batch_put;
        foreach my $rec (@$records) {
            my $rid  = $rec->[0];
            next unless defined $rid && $rid ne '';
            next if exists $map{$rid}; # Duplicate prevention

            my $norm = $self->normalize_sort_key( $rec->[$blk], $type, $len );
            $map{$rid} = $norm;
            $batch_put{"$pfx$blk:$rid"} = $norm;
        }

        if (%batch_put) {
            my ($existing_range) = $self->index_get( $index_path, "$pfx$blk:vals", 'raw' );
            my %uniq_vals;
            if (defined $existing_range && length($existing_range)) {
                $existing_range = $self->utf_decode($existing_range);
                $uniq_vals{$_} = 1 for split /\t/, $existing_range;
            }
            foreach my $rec (@$records) {
                my $v = $rec->[$blk];
                $v = $self->utf_decode($v) if defined $v;
                $uniq_vals{$v} = 1 if defined $v && $v ne '';
            }
            my $is_num = 1;
            for my $k ( keys %uniq_vals ) {
                if ( $k !~ /^-?[0-9]+(?:\.[0-9]+)?$/ ) {
                    $is_num = 0;
                    last;
                }
            }
            my @sorted_vals = $is_num ? ( sort { $a <=> $b } keys %uniq_vals ) : ( sort { $a cmp $b } keys %uniq_vals );
            $batch_put{"$pfx$blk:vals"} = join( "\t", @sorted_vals ) if @sorted_vals;

            my @sorted_keys = grep { defined $_ && $_ > 0 } sort { ( ( $map{$a} // '' ) cmp ( $map{$b} // '' ) ) || ( $a <=> $b ) } keys %map;
            $self->index_put( $index_path, $sort_key_name, \@sorted_keys, "ids" );
            $self->index_put( $index_path, \%batch_put, "raw" );
        }
    }

    $self->table_close($index_path);
    $self->flock_close( $tableid, "records" );
}

sub sort_modify {
    my ( $self, $table_path, $table_info, $pairs, $tier ) = @_;

    return unless exists $table_info->{sort_block};
    return unless ref($pairs) eq 'ARRAY' && @$pairs;

    my $pfx = defined $tier && $tier =~ /^[AB]$/i ? uc("$tier") . ":" : "";

    my ($tableid) = ( $table_path =~ /([^\\\/]+)$/ );
    my $index_path = "${table_path}.inx";

    $self->flock_open( $tableid, "write", "records" );
    unless ( $self->table_write($index_path) ) {
        $self->flock_close( $tableid, "records" );
        return;
    }

    foreach my $cfg ( @{ $table_info->{sort_block} } ) {
        my ( $blk, $type, $len );
        if ( ref($cfg) eq 'HASH' ) {
            $blk  = $cfg->{blk} // $cfg->{block} // 0;
            $type = $cfg->{type};
            $len  = $cfg->{len} // 8;
        }
        else {
            $blk  = $cfg;
            $type = undef;
            $len  = 8;
        }
        $blk = $self->resolve_block_idx( $tableid, $blk ) if $tableid;

        # Resolve type from schema blocks if not explicitly set
        if ( ( !defined $type || $type eq '' || $type eq 'auto' ) && $table_info->{blocks} ) {
            if ( ref($table_info->{blocks}) eq 'ARRAY' && ref($table_info->{blocks}[$blk]) eq 'HASH' ) {
                $type = $table_info->{blocks}[$blk]{type};
            }
        }
        $type ||= 'string';

        my $sort_key_name = "$pfx$blk:keys";
        my ( undef, @keys ) = $self->index_get( $index_path, $sort_key_name, "ids" );
        my %map;
        if (@keys) {
            my @norm_keys = map { "$pfx$blk:$_" } @keys;
            my $norm_map = $self->index_get( $index_path, \@norm_keys, "raw" );
            if ($norm_map) {
                for my $k (@keys) {
                    my $v = $norm_map->{"$pfx$blk:$k"};
                    $map{$k} = $v if defined $v;
                }
            }
        }

        my %batch_put;
        my $modified = 0;
        foreach my $pair (@$pairs) {
            my ( $rid, $old_rec, $new_rec ) = @$pair;

            my $old_norm = $map{$rid} // '';
            my $new_norm = $self->normalize_sort_key( $new_rec->[$blk], $type, $len );

            next if $old_norm eq $new_norm;

            $map{$rid} = $new_norm;
            $batch_put{"$pfx$blk:$rid"} = $new_norm;
            $modified = 1;
        }

        if ($modified) {
            my ($existing_range) = $self->index_get( $index_path, "$pfx$blk:vals", 'raw' );
            my %uniq_vals;
            if (defined $existing_range && length($existing_range)) {
                $existing_range = $self->utf_decode($existing_range);
                $uniq_vals{$_} = 1 for split /\t/, $existing_range;
            }
            my $field_path = "${table_path}.fld";
            foreach my $pair (@$pairs) {
                my $old_v = defined $pair->[1]->[$blk] ? $self->utf_decode($pair->[1]->[$blk]) : undef;
                my $new_v = defined $pair->[2]->[$blk] ? $self->utf_decode($pair->[2]->[$blk]) : undef;
                $uniq_vals{$new_v} = 1 if defined $new_v && $new_v ne '';
                if ( defined $old_v && $old_v ne '' && ( !defined $new_v || $new_v ne $old_v ) ) {
                    if ( -e $field_path ) {
                        my $old_raw = $self->utf_encode($old_v);
                        my ($rem) = $self->index_get( $field_path, "$pfx$blk:$old_raw", 'raw' );
                        if ( !defined $rem || length($rem) < 8 ) {
                            delete $uniq_vals{$old_v};
                        }
                    }
                }
            }
            my $is_num = ( $type eq 'num' || $type eq 'decimal' ) ? 1 : 0;
            if ( !$is_num && %uniq_vals ) {
                $is_num = 1;
                for my $k ( keys %uniq_vals ) {
                    if ( $k !~ /^-?[0-9]+(?:\.[0-9]+)?$/ ) {
                        $is_num = 0;
                        last;
                    }
                }
            }
            my @sorted_vals = $is_num ? ( sort { $a <=> $b } keys %uniq_vals ) : ( sort { $a cmp $b } keys %uniq_vals );
            if (@sorted_vals) {
                $batch_put{"$pfx$blk:vals"} = join( "\t", @sorted_vals );
            }
            else {
                $self->index_del( $index_path, "$pfx$blk:vals" );
            }

            my @sorted_keys = grep { defined $_ && $_ > 0 } sort { ( ( $map{$a} // '' ) cmp ( $map{$b} // '' ) ) || ( $a <=> $b ) } keys %map;
            $self->index_put( $index_path, $sort_key_name, \@sorted_keys, "ids" );
            $self->index_put( $index_path, \%batch_put, "raw" ) if %batch_put;
        }

    }

    $self->table_close($index_path);
    $self->flock_close( $tableid, "records" );
}

sub sort_del {
    my ( $self, $table_path, $table_info, $records, $tier ) = @_;

    return unless exists $table_info->{sort_block};
    return unless ref($records) eq 'ARRAY' && @$records;

    my ($tableid) = ( $table_path =~ /([^\\\/]+)$/ );
    my $index_path = "${table_path}.inx";
    return unless -e $index_path;

    my @tiers = ref($tier) eq 'ARRAY' ? @$tier : ( defined $tier && length($tier) ? ($tier) : (undef) );

    $self->flock_open( $tableid, "write", "records" );
    if ( $self->table_write($index_path) ) {
        my @del_ids = map { $_->[0] } grep { defined $_->[0] } @$records;
        my %del_map = map { $_ => 1 } @del_ids;

        for my $t (@tiers) {
            my $pfx = defined $t && $t =~ /^[AB]$/i ? uc("$t") . ":" : "";

            foreach my $cfg ( @{ $table_info->{sort_block} } ) {
                my $blk = ref($cfg) eq 'HASH' ? ( $cfg->{blk} // $cfg->{block} // 0 ) : $cfg;
                $blk    = $self->resolve_block_idx( $tableid, $blk ) if $tableid;
                my $type = ref($cfg) eq 'HASH' ? $cfg->{type} : undef;
                if ( ( !defined $type || $type eq '' || $type eq 'auto' ) && $table_info->{blocks} ) {
                    if ( ref($table_info->{blocks}) eq 'ARRAY' && ref($table_info->{blocks}[$blk]) eq 'HASH' ) {
                        $type = $table_info->{blocks}[$blk]{type};
                    }
                }
                $type ||= 'string';

                my $sort_key_name = "$pfx$blk:keys";

                my ($raw_keys) = $self->index_get( $index_path, $sort_key_name, "raw" );
                if ( defined $raw_keys && length($raw_keys) >= 8 && length($raw_keys) % 8 == 0 ) {
                    my $orig_len = length($raw_keys);
                    $raw_keys = $self->bin_punch( $raw_keys, \@del_ids );
                    if ( length($raw_keys) != $orig_len ) {
                        if ( length($raw_keys) > 0 ) {
                            $self->index_put( $index_path, $sort_key_name, $raw_keys, "bin" );
                        }
                        else {
                            $self->index_del( $index_path, $sort_key_name );
                            $self->index_del( $index_path, "$pfx$blk:vals" );
                        }
                    }
                }
                else {
                    my ( undef, @keys ) = $self->index_get( $index_path, $sort_key_name );
                    @keys = grep { !$del_map{$_} } @keys;
                    if (@keys) {
                        $self->index_put( $index_path, $sort_key_name, \@keys, "ids" );
                    }
                    else {
                        $self->index_del( $index_path, $sort_key_name );
                        $self->index_del( $index_path, "$pfx$blk:vals" );
                    }
                }

                # Check and prune deleted values from $pfx$blk:vals if no remaining keys in .fld
                my $field_path = "${table_path}.fld";
                if ( -e $field_path ) {
                    my ($existing_vals) = $self->index_get( $index_path, "$pfx$blk:vals", 'raw' );
                    if ( defined $existing_vals && length($existing_vals) ) {
                        $existing_vals = $self->utf_decode($existing_vals);
                        my %uniq_vals = map { $_ => 1 } split /\t/, $existing_vals;
                        my $vals_changed = 0;
                        foreach my $rec (@$records) {
                            my $v = defined $rec->[$blk] ? $self->utf_decode($rec->[$blk]) : undef;
                            next unless defined $v && $v ne '';
                            if ( exists $uniq_vals{$v} ) {
                                my $raw_v = $self->utf_encode($v);
                                my ($rem) = $self->index_get( $field_path, "$pfx$blk:$raw_v", 'raw' );
                                if ( !defined $rem || length($rem) < 8 ) {
                                    delete $uniq_vals{$v};
                                    $vals_changed = 1;
                                }
                            }
                        }

                        if ($vals_changed) {
                            if (%uniq_vals) {
                                my $is_num = ( $type eq 'num' || $type eq 'decimal' ) ? 1 : 0;
                                if ( !$is_num ) {
                                    $is_num = 1;
                                    for my $k ( keys %uniq_vals ) {
                                        if ( $k !~ /^-?[0-9]+(?:\.[0-9]+)?$/ ) {
                                            $is_num = 0;
                                            last;
                                        }
                                    }
                                }
                                my @sorted_vals = $is_num ? ( sort { $a <=> $b } keys %uniq_vals ) : ( sort { $a cmp $b } keys %uniq_vals );
                                $self->index_put( $index_path, "$pfx$blk:vals", join( "\t", @sorted_vals ), 'raw' );
                            }
                            else {
                                $self->index_del( $index_path, "$pfx$blk:vals" );
                            }
                        }
                    }
                }

                my @del_keys = map { "$pfx$blk:$_" } @del_ids;
                $self->index_del( $index_path, \@del_keys ) if @del_keys;
            }
        }
        $self->table_close($index_path);
    }
    $self->flock_close( $tableid, "records" );
}

# $adb->normalize_sort_key($value, $type, $len)
# ------------------------------------------------
sub normalize_sort_key {
    my ( $self, $value, $type, $len ) = @_;

    $type ||= 'string';
    $len  ||= 8;

    # Referans Koruması: ARRAY/HASH ref geldiyse skalar değere indirge
    if ( ref($value) eq 'ARRAY' ) {
        $value = $value->[0];
    }
    elsif ( ref($value) eq 'HASH' ) {
        $value = ''; # Hash tipleri sıralamaya dahil edilmez
    }
    elsif ( ref($value) ) {
        $value = "$value";
    }

    $value //= '';

    # 1. Sayısal Normalizasyon (Sınır: -1e12 ile +9e12 arası, 20 karakter sabit genişlik)
    if ( $type eq 'num' || $type eq 'decimal' ) {
        my $num = ( $value =~ /^-?[0-9]+(?:\.[0-9]+)?$/ ) ? $value : 0;
        return sprintf( "%020.6f", $num + 1_000_000_000_000 );
    }

    # 2. Tarih Normalizasyonu
    elsif ( $type eq 'date' ) {
        my $dateid = $self->str2dateid($value);
        return $dateid ? sprintf( "%-14s", $dateid ) : "00000000000000";
    }

    # 3. Metin (String) Normalizasyonu (Alfanümerik temizlik)
    else {
        my $str = lc( $self->to_ascii($value) );
        $str =~ s/[^\w]//g; # Alfanümerik dışındaki karakterler elenir
        if ( length($str) > $len ) {
            $str = substr( $str, 0, $len );
        }
        else {
            $str .= " " x ( $len - length($str) );
        }
        return $str;
    }
}

# $adb->sort_by_block($tableid, \@rids, $sort_opt)
# $norm_opt = $self->normalize_sort_opt($sort_arg);
# Normalizes sorting options:
#   sort => { blk => 2 }                 -> Default: sondan başa (desc: Z->A / 99->0)
#   sort => 2                            -> Default: sondan başa (desc: Z->A / 99->0)
#   sort => { blk => 2, reverse => 1 }   -> Tersi: baştan sona (asc: A->Z / 0->99)
#   sort => { blk => 2, reverse => 0 }   -> Sondan başa (desc)
#   sort => { blk => 2, dir => 'asc' }   -> Baştan sona (asc)
#   sort => { blk => 2, dir => 'desc' }  -> Sondan başa (desc)
# ------------------------------------------------
sub normalize_sort_opt {
    my ( $self, $s_opt ) = @_;
    return undef unless defined $s_opt && $s_opt ne '';

    my ( $blk, $reverse, $dir );

    if ( ref($s_opt) eq 'HASH' ) {
        $blk = $s_opt->{blk} // $s_opt->{block} // $s_opt->{field} // 0;
        if ( exists $s_opt->{reverse} ) {
            $reverse = $s_opt->{reverse} ? 1 : 0;
            $dir     = $reverse ? 'asc' : 'desc';
        }
        elsif ( exists $s_opt->{dir} ) {
            $dir     = lc( $s_opt->{dir} );
            $reverse = ( $dir eq 'asc' ) ? 1 : 0;
        }
        elsif ( exists $s_opt->{order} ) {
            $dir     = lc( $s_opt->{order} );
            $reverse = ( $dir eq 'asc' ) ? 1 : 0;
        }
        else {
            # Varsayılan: sondan başa (desc)
            $reverse = 0;
            $dir     = 'desc';
        }
    }
    elsif ( $s_opt =~ /^-(.+)$/ ) {
        $blk     = $1;
        $reverse = 1;
        $dir     = 'asc';
    }
    elsif ( $s_opt =~ /^(.+?)\s+(desc|asc|reverse)$/i ) {
        $blk     = $1;
        $reverse = ( lc($2) eq 'asc' || lc($2) eq 'reverse' ) ? 1 : 0;
        $dir     = $reverse ? 'asc' : 'desc';
    }
    elsif ( $s_opt =~ /^(asc|desc|reverse)$/i ) {
        $blk     = 0;
        $reverse = ( lc($1) eq 'asc' || lc($1) eq 'reverse' ) ? 1 : 0;
        $dir     = $reverse ? 'asc' : 'desc';
    }
    else {
        $blk     = $s_opt;
        $reverse = 0;
        $dir     = 'desc';
    }

    return {
        blk     => $blk,
        reverse => $reverse,
        dir     => $dir,
        ( ( ref($s_opt) eq 'HASH' && $s_opt->{type} ) ? ( type => $s_opt->{type} ) : () ),
    };
}

# $adb->sort_by_block($tableid, \@rids, $sort_opt)
# ------------------------------------------------
sub sort_by_block {
    my ( $self, $tableid, $ids_ref, $s_opt ) = @_;

    return () unless ref($ids_ref) eq 'ARRAY' && @$ids_ref;
    return $self->db_sortid( $tableid, @$ids_ref ) unless $s_opt;

    my $norm = $self->normalize_sort_opt($s_opt);
    my $blk  = $norm->{blk} // 0;
    $blk     = $self->resolve_block_idx( $tableid, $blk ) if $tableid;
    my $dir  = $norm->{dir} // 'desc';

    # If target block is ID (block 0 or 'id'), sort by primary key ID via array_sort
    if ( !$blk || $blk eq '0' || $blk eq 'id' ) {
        my $id_sort_type = ( $self->config('use_simple') || ( $tableid && $self->table_attr( $tableid, 'use_simple' ) ) ) ? 'ascii' : 'num';
        return $self->array_sort( $id_sort_type, $dir, undef, @$ids_ref );
    }

    my $table_info  = $tableid ? $self->table_info($tableid) : undef;
    my $table_path  = $self->table_path($tableid);
    my $index_path  = "${table_path}.inx";

    my $has_sort_block = 0;
    my $type = $norm->{type} // 'auto';
    if ( $table_info && exists $table_info->{sort_block} ) {
        foreach my $cfg ( @{ $table_info->{sort_block} } ) {
            my $cb = ref($cfg) eq 'HASH' ? ( $cfg->{blk} // $cfg->{block} ) : $cfg;
            if ( defined $cb && $cb == $blk ) {
                $has_sort_block = 1;
                $type = $cfg->{type} if ref($cfg) eq 'HASH' && $cfg->{type};
                last;
            }
        }
    }

    my $use_junk = $table_info ? $table_info->{use_junk} : undef;
    my $pfx = ( $use_junk && ref($s_opt) eq 'HASH' && $s_opt->{tier} ) ? uc($s_opt->{tier}) . ':' : '';
    my $sort_key_name = "$pfx$blk:keys";

    # Fast path: Pre-sorted binary key buffer from .inx ($blk:keys)
    if ( $has_sort_block && -e $index_path ) {
        my ( undef, @sorted_master_keys ) = $self->index_get( $index_path, $sort_key_name, "ids", 0, 0, $dir );
        if (@sorted_master_keys) {
            my %matched = map { $_ => 1 } @$ids_ref;
            my @ordered = grep { delete $matched{$_} } @sorted_master_keys;
            push @ordered, keys %matched if %matched;
            return @ordered;
        }
    }

    # Fallback when sort index is not built: fetch records and sort via array_sort
    if ( ( !defined $type || $type eq 'auto' ) && $table_info && $table_info->{blocks} ) {
        if ( ref($table_info->{blocks}) eq 'ARRAY' && ref($table_info->{blocks}[$blk]) eq 'HASH' ) {
            my $bt = $table_info->{blocks}[$blk]{type} // '';
            $type = 'num' if $bt =~ /^(num|number|int|float|decimal)$/;
        }
    }

    my @recs = $self->read_list( $tableid, $ids_ref );
    if (@recs) {
        @recs = $self->array_sort( $type, $dir, $blk, @recs );
        return map { $_->[0] } @recs;
    }

    return $self->db_sortid( $tableid, @$ids_ref );
}

# $adb->sort_by_block_records($tableid, \@records, $sort_opt)
# ------------------------------------------------
sub sort_by_block_records {
    my ( $self, $tableid, $recs_ref, $s_opt ) = @_;

    return () unless ref($recs_ref) eq 'ARRAY' && @$recs_ref;
    return $self->db_sortid( $tableid, @$recs_ref ) unless $s_opt;

    my $norm = $self->normalize_sort_opt($s_opt);
    my $blk  = $norm->{blk} // 0;
    $blk     = $self->resolve_block_idx( $tableid, $blk ) if $tableid;
    my $dir  = $norm->{dir} // 'desc';

    my $table_info = $tableid ? $self->table_info($tableid) : undef;
    my $type = $norm->{type} // 'auto';
    if ( ( !defined $type || $type eq 'auto' ) && $table_info && exists $table_info->{sort_block} ) {
        foreach my $cfg ( @{ $table_info->{sort_block} } ) {
            my $cb = ref($cfg) eq 'HASH' ? ( $cfg->{blk} // $cfg->{block} ) : $cfg;
            if ( defined $cb && $cb == $blk ) {
                $type = $cfg->{type} if ref($cfg) eq 'HASH' && $cfg->{type};
                last;
            }
        }
    }
    if ( ( !defined $type || $type eq 'auto' ) && $table_info && $table_info->{blocks} ) {
        if ( ref($table_info->{blocks}) eq 'ARRAY' && ref($table_info->{blocks}[$blk]) eq 'HASH' ) {
            my $bt = $table_info->{blocks}[$blk]{type} // '';
            $type = 'num' if $bt =~ /^(num|number|int|float|decimal)$/;
        }
    }
    $type //= ( $blk == 0 ) ? ( ( $self->config('use_simple') || ( $table_info && $table_info->{use_simple} ) ) ? 'ascii' : 'num' ) : 'auto';

    return $self->array_sort( $type, $dir, $blk, @$recs_ref );
}

# ------------------------------------------------
# Autocomplete / Suggest Index Lifecycle Methods (.ajx)
# ------------------------------------------------

sub _extract_suggest_sentences {
    my ( $self, $table_info, $rec, $rdbm_recs, $rdbm_blocks ) = @_;

    return () unless ref($table_info) eq 'HASH' && ref($rec) eq 'ARRAY';
    my $suggest_blocks = $table_info->{suggest_block};
    return () unless ref($suggest_blocks) eq 'ARRAY' && @$suggest_blocks;

    my %join_left_blocks;
    if ( ref( $table_info->{suggest_join} ) eq 'ARRAY' ) {
        for my $rule ( @{ $table_info->{suggest_join} } ) {
            if ( ref($rule) eq 'ARRAY' && @$rule ) {
                $join_left_blocks{ $rule->[0] } = 1;
            }
        }
    }

    my %block_vals;
    for my $blk ( @$suggest_blocks ) {
        my $real_blk = ref($blk) eq 'ARRAY' ? $blk->[0] : $blk;
        my $val = $rec->[$real_blk];
        next unless defined $val && $val ne '';

        my $rdbm = $rdbm_blocks ? $rdbm_blocks->{$real_blk} : undef;
        if ( $rdbm ) {
            my $target_table = $rdbm->{table};
            my $disp         = $rdbm->{display} // 1;
            my @parts;
            for my $sid ( split /[,;]/, $val ) {
                $sid =~ s/^\s+|\s+$//g;
                next unless length $sid;
                if ( my $target_rec = $rdbm_recs->{$target_table}->{$sid} ) {
                    my $name = $target_rec->[$disp];
                    if ( defined $name && length $name ) {
                        $name =~ s/^\s+|\s+$//g;
                        push @parts, $name if length $name;
                    }
                }
            }
            $block_vals{$real_blk} = \@parts if @parts;
        }
        else {
            $val =~ s/^\s+|\s+$//g;
            if ( length $val ) {
                if ( $val =~ /^\d+(\s*[,;]\s*\d+)+$/ || ( $join_left_blocks{$real_blk} && $val =~ /[,;]/ ) ) {
                    my @parts = grep { length } split /\s*[,;]\s*/, $val;
                    $block_vals{$real_blk} = \@parts if @parts;
                }
                else {
                    $block_vals{$real_blk} = [ $val ];
                }
            }
        }
    }

    my @sentences;
    # 1. Standalone sentences
    for my $blk ( @$suggest_blocks ) {
        my $real_blk = ref($blk) eq 'ARRAY' ? $blk->[0] : $blk;
        if ( my $parts = $block_vals{$real_blk} ) {
            push @sentences, @$parts;
            if ( @$parts > 1 ) {
                push @sentences, join( ' ', @$parts );
            }
        }
    }

    # 2. Joined sentences based on suggest_join
    if ( ref( $table_info->{suggest_join} ) eq 'ARRAY' ) {
        for my $rule ( @{ $table_info->{suggest_join} } ) {
            next unless ref($rule) eq 'ARRAY' && @$rule >= 2;
            my ( $b1, $b2 ) = ( $rule->[0], $rule->[1] );
            my $p1 = $block_vals{$b1};
            my $p2 = $block_vals{$b2};
            next unless $p1 && @$p1 && $p2 && @$p2;

            for my $s1 (@$p1) {
                for my $s2 (@$p2) {
                    push @sentences, "$s1 $s2";
                }
            }
            if ( @$p1 > 1 ) {
                my $all_p1 = join( ' ', @$p1 );
                for my $s2 (@$p2) {
                    push @sentences, "$all_p1 $s2";
                }
            }
        }
    }

    my %seen;
    @sentences = grep { defined $_ && length($_) >= 2 && !$seen{$_}++ } @sentences;
    return @sentences;
}

sub _extract_words_and_transitions {
    my ( $self, @sentences ) = @_;

    my ( %word_freq, %transitions );

    for my $sent (@sentences) {
        # 1. Strip punctuation (commas, dots, colons, brackets, quotes, etc.)
        $sent =~ s/[.,:;()\[\]{}"“”?!\\\/&_+*~^%#@=<>|]/ /g;
        # 2. Clean isolated/dangling hyphens and quotes (e.g. " - ", " ' ")
        $sent =~ s/(?:^|\s)[-\'\x{2019}\x{2018}\x{2032}\x{02BC}]+(?=\s|$)/ /g;

        my @raw_words = split /\s+/, $sent;
        my @word_tokens;

        for my $rw (@raw_words) {
            $rw =~ s/^[^\w\x80-\xff]+|[^\w\x80-\xff]+$//g;
            next unless length($rw) >= 2;

            # Yazma modu (is_write = 1), no_ascii = 1 (preserve alphabet_chars)
            my $norm_str = $self->normalize_word( $rw, 1, 1 );
            my @toks = grep { length($_) >= 2 } split /\s+/, $norm_str;
            next unless @toks;

            for my $tok (@toks) {
                $word_freq{$tok}{disp} //= $tok;
                $word_freq{$tok}{cnt}++;
            }
            push @word_tokens, \@toks;
        }

        for ( my $i = 0; $i < $#word_tokens; $i++ ) {
            for my $n1 ( @{ $word_tokens[$i] } ) {
                my $a1 = $self->to_ascii($n1);
                for my $n2 ( @{ $word_tokens[$i + 1] } ) {
                    my $a2 = $self->to_ascii($n2);
                    $transitions{$n1}{$n2}{disp} //= $n2;
                    $transitions{$n1}{$n2}{cnt}++;
                    if ( defined $a1 && $a1 ne $n1 ) {
                        $transitions{$a1}{$n2}{disp} //= $n2;
                        $transitions{$a1}{$n2}{cnt}++;
                    }
                }
            }
        }
    }

    return ( \%word_freq, \%transitions );
}

sub suggest_add {
    my ( $self, $table_path, $table_info, $tableid, $records, $tier ) = @_;

    return unless exists $table_info->{suggest_block};
    return unless ref($records) eq 'ARRAY' && @$records;

    # 1. Identify RDBM blocks and prepare pre-fetch
    my %rdbm_blocks;
    for my $blk ( @{ $table_info->{suggest_block} } ) {
        my ( $real_blk, $src_table, $src_display ) =
            ref($blk) eq 'ARRAY' ? ( $blk->[0], $blk->[1], $blk->[2] )
                                 : ( $blk,       undef,     undef      );

        if ( !$src_table ) {
            ( $src_table, $src_display ) = $self->rdbm_target( $table_info, $real_blk );
        }
        if ( $src_table ) {
            $src_display //= 1;
            $rdbm_blocks{$real_blk} = { table => $src_table, display => $src_display };
        }
    }

    # 2. Collect unique foreign IDs across records
    my ( %foreign_ids, %rdbm_recs );
    if ( %rdbm_blocks ) {
        for my $rec (@$records) {
            for my $real_blk ( keys %rdbm_blocks ) {
                my $val = $rec->[$real_blk];
                next unless defined $val && $val ne '';
                my $target_table = $rdbm_blocks{$real_blk}->{table};
                for my $id ( split /[,;]/, $val ) {
                    $id =~ s/^\s+|\s+$//g;
                    $foreign_ids{$target_table}->{$id} = 1 if $id =~ /^\d+$/;
                }
            }
        }
        for my $target_table ( keys %foreign_ids ) {
            my @ids = keys %{ $foreign_ids{$target_table} };
            next unless @ids;
            my @target_records = $self->read_list( $target_table, \@ids );
            $rdbm_recs{$target_table} = { map { $_->[0] => $_ } @target_records };
        }
    }

    # 3. Extract sentences across all records in batch
    my @all_sentences;
    for my $rec (@$records) {
        push @all_sentences, $self->_extract_suggest_sentences( $table_info, $rec, \%rdbm_recs, \%rdbm_blocks );
    }
    return unless @all_sentences;

    my ( $word_freq, $transitions ) = $self->_extract_words_and_transitions( @all_sentences );
    return unless %$word_freq;

    my $ajx_path = "${table_path}.ajx";

    # Open .ajx for writing
    my $ajx_opened = 0;
    if ( !$self->{_db}->{$ajx_path} ) {
        $self->table_write($ajx_path) or do {
            $self->transact_error( $ajx_path, "cannot open .ajx" );
            return;
        };
        $ajx_opened = 1;
    }

    # 4. Prepare w:* prefix keys (Word prefix index, max 10 per prefix)
    my %prefixes_to_update;
    for my $norm ( keys %$word_freq ) {
        my $disp = $word_freq->{$norm}{disp};
        my $cnt  = $word_freq->{$norm}{cnt};
        my $max_len = length($norm) < 12 ? length($norm) : 12;
        for ( my $len = 2; $len <= $max_len; $len++ ) {
            my $pfx = substr($norm, 0, $len);
            $prefixes_to_update{$pfx}{$norm} = [ $disp, $cnt ];
        }
        my $ascii_norm = $self->to_ascii($norm);
        if ( defined $ascii_norm && $ascii_norm ne $norm ) {
            my $a_len = length($ascii_norm) < 12 ? length($ascii_norm) : 12;
            for ( my $len = 2; $len <= $a_len; $len++ ) {
                my $a_pfx = substr($ascii_norm, 0, $len);
                $prefixes_to_update{$a_pfx}{$norm} = [ $disp, $cnt ];
            }
        }
    }

    my @pfx_keys     = keys %prefixes_to_update;
    my @norm1_keys   = keys %$transitions;
    my @fetch_keys   = ( ( map { "w:$_" } @pfx_keys ), ( map { "n:$_" } @norm1_keys ) );
    my $existing_ajx = @fetch_keys ? $self->recs_get( $ajx_path, @fetch_keys ) : {};
    my @ajx_to_put;

    for my $pfx (@pfx_keys) {
        my $db_key = "w:$pfx";
        my %merged;
        if ( my $raw = $existing_ajx->{$db_key} ) {
            my $old_items = $self->db_decode($raw);
            if ( ref($old_items) eq 'ARRAY' ) {
                for my $it (@$old_items) {
                    next unless ref($it) eq 'ARRAY';
                    my $n = $self->to_ascii( $self->lc($it->[0]) );
                    $merged{$n} = [ $it->[0], $it->[1] ];
                }
            }
        }
        for my $n ( keys %{ $prefixes_to_update{$pfx} } ) {
            my $new_it = $prefixes_to_update{$pfx}{$n};
            if ( exists $merged{$n} ) {
                $merged{$n}->[1] += $new_it->[1];
            }
            else {
                $merged{$n} = [ $new_it->[0], $new_it->[1] ];
            }
        }
        my @sorted = sort {
            $merged{$b}->[1] <=> $merged{$a}->[1]
            || $a cmp $b
        } keys %merged;
        @sorted = @sorted[0 .. 9] if @sorted > 10;
        my @payload = map { $merged{$_} } @sorted;
        push @ajx_to_put, [ $db_key, $self->db_encode(\@payload) ];
    }

    # 5. Prepare n:* transition keys (Next word transitions, up to 300)
    for my $norm1 (@norm1_keys) {
        my $db_key = "n:$norm1";
        my %merged;
        if ( my $raw = $existing_ajx->{$db_key} ) {
            my $old_items = $self->db_decode($raw);
            if ( ref($old_items) eq 'ARRAY' ) {
                for my $it (@$old_items) {
                    next unless ref($it) eq 'ARRAY';
                    my $n2 = $it->[2] // $self->to_ascii( $self->lc($it->[0]) );
                    $merged{$n2} = { disp => $it->[0], cnt => $it->[1] };
                }
            }
        }
        my $new_t = $transitions->{$norm1};
        for my $n2 ( keys %$new_t ) {
            if ( exists $merged{$n2} ) {
                $merged{$n2}{cnt} += $new_t->{$n2}{cnt};
            }
            else {
                $merged{$n2} = { disp => $new_t->{$n2}{disp}, cnt => $new_t->{$n2}{cnt} };
            }
        }
        my @sorted = sort {
            $merged{$b}{cnt} <=> $merged{$a}{cnt}
            || $a cmp $b
        } keys %merged;
        @sorted = @sorted[0 .. 299] if @sorted > 300;
        my @payload = map {
            [ $merged{$_}{disp}, $merged{$_}{cnt}, $_ ]
        } @sorted;
        push @ajx_to_put, [ $db_key, $self->db_encode(\@payload) ];
    }

    $self->recs_put( [ $ajx_path, $tableid ], @ajx_to_put ) if @ajx_to_put;

    if ($ajx_opened) {
        $self->table_close($ajx_path);
    }

    return 1;
}

# Resolves block index from either numeric integer or schema block name/id.
# ------------------------------------------------
sub resolve_block_idx {
    my ( $self, $tableid, $block ) = @_;
    return unless defined $block && $block ne '';
    return 0 + $block if $block =~ /^\d+$/;
    my $info = $self->table_info($tableid);
    if ( $info && $info->{blocks} ) {
        if ( ref( $info->{blocks} ) eq 'ARRAY' ) {
            for my $i ( 0 .. $#{ $info->{blocks} } ) {
                my $b = $info->{blocks}->[$i];
                if ( ref($b) eq 'HASH' ) {
                    return $i if ( defined $b->{id}   && lc( $b->{id} )   eq lc($block) );
                    return $i if ( defined $b->{name} && lc( $b->{name} ) eq lc($block) );
                }
                elsif ( defined $b && lc($b) eq lc($block) ) {
                    return $i;
                }
            }
        }
        elsif ( ref( $info->{blocks} ) eq 'HASH' ) {
            for my $k ( keys %{ $info->{blocks} } ) {
                my $b = $info->{blocks}->{$k};
                if ( ref($b) eq 'HASH' ) {
                    return $k if ( defined $b->{id}   && lc( $b->{id} )   eq lc($block) );
                    return $k if ( defined $b->{name} && lc( $b->{name} ) eq lc($block) );
                }
                elsif ( defined $b && lc($b) eq lc($block) ) {
                    return $k;
                }
            }
        }
    }
    return $block;
}

# Normalizes range specifications embedded inside filter => { block => { min => ..., max => ... } }.
# Default min = 0 if omitted; max = undef (unbounded) if omitted.
# ------------------------------------------------
sub normalize_range_opts {
    my ( $self, $tableid, $opts ) = @_;
    return unless $opts && ref($opts) eq 'HASH';

    my $filter = $opts->{filter} // $opts->{where} // $opts->{match} // $opts;
    return unless $filter && ref($filter) eq 'HASH';

    my @items;
    for my $k ( keys %$filter ) {
        my $v = $filter->{$k};
        next unless defined $v && ref($v) eq 'HASH';
        if ( exists $v->{min} || exists $v->{max} ) {
            push @items, { block => $k, %$v };
        }
    }
    return unless @items;

    my @normalized;
    for my $item (@items) {
        my $blk = $item->{block} // $item->{blk} // $item->{field};
        next unless defined $blk && $blk ne '';
        my $blk_idx = $self->resolve_block_idx( $tableid, $blk );
        next unless defined $blk_idx && $blk_idx =~ /^\d+$/;

        my $min = $item->{min};
        my $max = $item->{max};
        push @normalized, {
            blk => 0 + $blk_idx,
            min => ( defined $min && $min ne '' ) ? 0 + $min : 0,
            max => ( defined $max && $max ne '' ) ? 0 + $max : undef,
        };
    }

    return @normalized ? \@normalized : undef;
}

# Slices sorted record IDs in numerical/chronological range [min, max] using $blk:range and $blk:keys in .inx.
# Returns packed (Q>)* binary buffer of matching record IDs, or '' if 0 matches, or undef if sort index unavailable.
# ------------------------------------------------
sub range_slice {
    my ( $self, $tableid, $blk, $min, $max, %opts ) = @_;

    return undef unless defined $tableid && defined $blk;
    my $table_info = $self->table_info($tableid);
    return undef unless $table_info;

    my $blk_idx = $self->resolve_block_idx( $tableid, $blk );
    return undef unless defined $blk_idx;

    # Check if $blk_idx is configured in sort_block
    my $is_sort = 0;
    if ( $table_info->{sort_block} ) {
        for my $cfg ( @{ $table_info->{sort_block} } ) {
            my $sblk = ref($cfg) eq 'HASH' ? ( $cfg->{blk} // $cfg->{block} // 0 ) : $cfg;
            $sblk = $self->resolve_block_idx( $tableid, $sblk );
            if ( defined $sblk && $sblk == $blk_idx ) {
                $is_sort = 1;
                last;
            }
        }
    }
    return undef unless $is_sort;

    # Check if $blk_idx is also configured in match_block (required for .fld boundary lookup)
    my $is_match = 0;
    if ( $table_info->{match_block} ) {
        for my $mblk ( @{ $table_info->{match_block} } ) {
            my $res_m = $self->resolve_block_idx( $tableid, $mblk );
            if ( defined $res_m && $res_m == $blk_idx ) {
                $is_match = 1;
                last;
            }
        }
    }
    return undef unless $is_match;

    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // 0 ) : 0;
    if ($use_ramdisk) {
        $self->ramdisk_ensure($tableid);
    }
    my $table_path = $self->table_path($tableid);
    my $idx_path   = $use_ramdisk ? $self->ramdisk_path($tableid) : $table_path;
    my $index_path = ( -e "${idx_path}.inx" ) ? "${idx_path}.inx" : "${table_path}.inx";
    my $field_path = ( -e "${idx_path}.fld" ) ? "${idx_path}.fld" : "${table_path}.fld";
    return undef unless -e $index_path && -e $field_path;

    my $tier = $opts{tier} // '';
    my $pfx  = ( defined $tier && $tier =~ /^[AB]$/i ) ? uc("$tier") . ":" : "";

    my ($range_raw) = $self->index_get( $index_path, "$pfx$blk_idx:vals", 'raw' );
    ($range_raw) = $self->index_get( $index_path, "$pfx$blk_idx:range", 'raw' ) unless defined $range_raw && length($range_raw);
    return undef unless defined $range_raw && length($range_raw);

    my @vals = split /\t/, $range_raw;
    return '' unless @vals;

    my $is_num = 1;
    my $check_limit = @vals > 20 ? 20 : $#vals;
    for my $idx ( 0 .. $check_limit ) {
        if ( defined $vals[$idx] && $vals[$idx] !~ /^-?[0-9]+(?:\.[0-9]+)?$/ ) {
            $is_num = 0;
            last;
        }
    }

    my ($v_first, $v_last);

    # Find $v_first (lowest existing value >= $min)
    if ( defined $min && $min ne '' ) {
        my ( $low, $high ) = ( 0, $#vals );
        my $found_idx = -1;
        while ( $low <= $high ) {
            my $mid = int( ( $low + $high ) / 2 );
            my $cmp = $is_num ? ( $vals[$mid] <=> $min ) : ( $vals[$mid] cmp $min );
            if ( $cmp >= 0 ) {
                $found_idx = $mid;
                $high = $mid - 1;
            }
            else {
                $low = $mid + 1;
            }
        }
        return '' if $found_idx == -1;
        $v_first = $vals[$found_idx];
    }
    else {
        $v_first = $vals[0];
    }

    # Find $v_last (highest existing value <= $max)
    if ( defined $max && $max ne '' ) {
        my ( $low, $high ) = ( 0, $#vals );
        my $found_idx = -1;
        while ( $low <= $high ) {
            my $mid = int( ( $low + $high ) / 2 );
            my $cmp = $is_num ? ( $vals[$mid] <=> $max ) : ( $vals[$mid] cmp $max );
            if ( $cmp <= 0 ) {
                $found_idx = $mid;
                $low = $mid + 1;
            }
            else {
                $high = $mid - 1;
            }
        }
        return '' if $found_idx == -1;
        $v_last = $vals[$found_idx];
    }
    else {
        $v_last = $vals[-1];
    }

    my $cmp_bounds = $is_num ? ( $v_first <=> $v_last ) : ( $v_first cmp $v_last );
    return '' if $cmp_bounds > 0;

    my $fld_map = $self->index_get( $field_path, [ "$pfx$blk_idx:$v_first", "$pfx$blk_idx:$v_last" ], 'raw' );
    return undef unless $fld_map && ref($fld_map) eq 'HASH';

    my $buf_first = $fld_map->{"$pfx$blk_idx:$v_first"};
    my $buf_last  = $fld_map->{"$pfx$blk_idx:$v_last"};
    return undef unless defined $buf_first && length($buf_first) >= 8;
    return undef unless defined $buf_last  && length($buf_last) >= 8;

    my $target_first = substr( $buf_first, 0, 8 );
    my $target_last  = substr( $buf_last, -8, 8 );

    my ($raw_keys) = $self->index_get( $index_path, "$pfx$blk_idx:keys", 'raw' );
    return undef unless defined $raw_keys && length($raw_keys) >= 8;

    my $pos_first = index( $raw_keys, $target_first );
    while ( $pos_first != -1 && ( $pos_first % 8 != 0 ) ) {
        $pos_first = index( $raw_keys, $target_first, $pos_first + 1 );
    }
    return undef if $pos_first == -1;

    my $pos_last = index( $raw_keys, $target_last, $pos_first );
    while ( $pos_last != -1 && ( $pos_last % 8 != 0 ) ) {
        $pos_last = index( $raw_keys, $target_last, $pos_last + 1 );
    }
    return undef if $pos_last == -1;

    return substr( $raw_keys, $pos_first, $pos_last - $pos_first + 8 );
}

# Filters a list of record IDs or records [ $id, @fields ] by numerical/chronological ranges.
# ------------------------------------------------
sub filter_ids_by_range {
    my ( $self, $tableid, $ids_ref, $range_spec ) = @_;
    return () unless $ids_ref && ref($ids_ref) eq 'ARRAY' && @$ids_ref;
    my $ranges = ref($range_spec) eq 'ARRAY' ? $range_spec : $self->normalize_range_opts( $tableid, { range => $range_spec } );
    return @$ids_ref unless $ranges && @$ranges;

    my $table_path  = $self->table_path($tableid);
    my $table_info  = $self->table_info($tableid);
    my $use_ramdisk = $table_info ? ( $table_info->{use_ramdisk} // 0 ) : 0;
    if ($use_ramdisk) {
        $self->ramdisk_ensure($tableid);
    }
    my $idx_path    = $use_ramdisk ? $self->ramdisk_path($tableid) : $table_path;
    my $index_path  = ( -e "${idx_path}.inx" ) ? "${idx_path}.inx" : "${table_path}.inx";
    my $fac_path    = ( -e "${idx_path}.fac" ) ? "${idx_path}.fac" : "${table_path}.fac";

    my @survivors = @$ids_ref;

    for my $rng (@$ranges) {
        my $blk = $rng->{blk};
        my $min = $rng->{min};
        my $max = $rng->{max};
        last unless @survivors;

        # 0. Fast path: Try range_slice from sort_block in .inx if available
        my $slice_raw = $self->range_slice( $tableid, $blk, $min, $max );
        if ( defined $slice_raw && length($slice_raw) >= 8 ) {
            my $slice_count = int( length($slice_raw) / 8 );
            # If survivors is small compared to slice size, do direct index() lookups in slice_raw (ultra fast, zero memory allocation)
            if ( @survivors <= 250 && $slice_count > @survivors ) {
                my @filtered;
                for my $item (@survivors) {
                    my $id = ref($item) eq 'ARRAY' ? $item->[0] : $item;
                    my $target = $self->bin_encode([$id]);
                    my $pos = index( $slice_raw, $target );
                    while ( $pos != -1 && ( $pos % 8 != 0 ) ) {
                        $pos = index( $slice_raw, $target, $pos + 1 );
                    }
                    if ( $pos != -1 ) {
                        push @filtered, $item;
                    }
                }
                @survivors = @filtered;
                next;
            }

            my ( undef, @m_ids ) = $self->bin_decode($slice_raw);
            my %m_map = map { $_ => 1 } @m_ids;
            if ( ref( $survivors[0] ) eq 'ARRAY' ) {
                @survivors = grep { $m_map{ $_->[0] } } @survivors;
            }
            else {
                @survivors = grep { $m_map{$_} } @survivors;
            }
            next;
        }
        elsif ( defined $slice_raw && length($slice_raw) == 0 ) {
            return (); # Conclusive: 0 records match this range
        }

        if ( ref( $survivors[0] ) eq 'ARRAY' ) {
            my @filtered;
            for my $r (@survivors) {
                next unless ref($r) eq 'ARRAY' && @$r > $blk && defined $r->[$blk];
                my $raw_v = $r->[$blk];
                my $num_v;
                if ( $raw_v =~ /^\s*(-?\d+(?:\.\d+)?)\s*$/ ) {
                    $num_v = 0 + $1;
                }
                elsif ( $raw_v =~ /(-?\d+(?:\.\d+)?)/ ) {
                    $num_v = 0 + $1;
                }
                next unless defined $num_v;
                next if defined $min && $num_v < $min;
                next if defined $max && $num_v > $max;
                push @filtered, $r;
            }
            @survivors = @filtered;
            next;
        }

        my %val_map;

        # 1. Try fetching from .fac ($blk:$rid)
        if ( -e $fac_path ) {
            my @req = map { "$blk:$_" } @survivors;
            my $raw_hash = $self->index_get( $fac_path, \@req, 'raw' );
            if ( $raw_hash && ref($raw_hash) eq 'HASH' ) {
                for my $rid (@survivors) {
                    my $v = $raw_hash->{"$blk:$rid"};
                    $val_map{$rid} = $v if defined $v && $v ne '';
                }
            }
        }

        # 2. Try fetching from .inx ($blk:$rid) if in sort_block
        my @missing = grep { !exists $val_map{$_} } @survivors;
        if ( @missing && -e $index_path ) {
            my @req = map { "$blk:$_" } @missing;
            my $raw_hash = $self->index_get( $index_path, \@req, 'raw' );
            if ( $raw_hash && ref($raw_hash) eq 'HASH' ) {
                for my $rid (@missing) {
                    my $v = $raw_hash->{"$blk:$rid"};
                    if ( defined $v && $v ne '' ) {
                        # If numeric sort key (offset by 1e12 in normalize_sort_key), restore raw numeric value
                        if ( $v =~ /^\s*(\d{20}\.\d{6})\s*$/ || ( $v =~ /^\s*(\d+(?:\.\d+)?)\s*$/ && $1 >= 900_000_000_000 ) ) {
                            $v = 0 + $v - 1_000_000_000_000;
                        }
                        $val_map{$rid} = $v;
                    }
                }
            }
        }

        # 3. Fallback: read records for any remaining missing IDs
        @missing = grep { !exists $val_map{$_} } @survivors;
        if (@missing) {
            my @recs = $self->read_list( $tableid, \@missing );
            for my $r (@recs) {
                if ( ref($r) eq 'ARRAY' && @$r > $blk ) {
                    $val_map{ $r->[0] } = $r->[$blk];
                }
            }
        }

        my @filtered;
        for my $rid (@survivors) {
            next unless exists $val_map{$rid} && defined $val_map{$rid};
            my $raw_v = $val_map{$rid};
            my $num_v;
            if ( $raw_v =~ /^\s*(-?\d+(?:\.\d+)?)\s*$/ ) {
                $num_v = 0 + $1;
            }
            elsif ( $raw_v =~ /(-?\d+(?:\.\d+)?)/ ) {
                $num_v = 0 + $1;
            }
            next unless defined $num_v;
            next if defined $min && $num_v < $min;
            next if defined $max && $num_v > $max;
            push @filtered, $rid;
        }
        @survivors = @filtered;
    }

    return @survivors;
}

1;



__END__

=encoding utf-8

=head1 NAME

AmberDB::Index - Inverted search, exact field match, binary sort, and URL slug rewrite indexing engine

=head1 SYNOPSIS

  # Indexing methods are called directly on the AmberDB instance ($adb):

  # 1. URL Slug generation and reverse lookup (.slg)
  my $slug     = $adb->set_slug("catalog_product", $record_ref, 1);
  my $slug_map = $adb->get_slug("catalog_product", 0, 101, 102);

  # 2. Monotonic sort key generation for fixed-width sorting (.inx)
  my $key      = $adb->normalize_sort_key("1250.50", "num");

=head1 DESCRIPTION

C<AmberDB::Index> manages flat-file inverted search indexes (C<.src>), exact field matching indexes (C<.fld>), primary and pre-sorted binary record indexes (C<.inx>), and bidirectional URL slug rewrite dictionaries (C<.slg>).

Facet forward indexing (C<.fac>) is handled by C<AmberDB::Index::Facet>, and dual-tier cold record indexing is managed by C<AmberDB::Index::Junk>.

B<Inheritance Note:> C<AmberDB> inherits from C<AmberDB::Index> via C<use parent>. All indexing methods can be called directly on C<$adb>.

=head1 METHODS

=head2 field_to_list($value, [$table_path], [$table_info], [$blk])

Converts ARRAY references, comma/semicolon-delimited strings, or single scalars into a normalized list of trimmed values.
When C<$table_path> and C<$blk> are supplied, performs non-mutating, read-only ID resolution from C<.unq> or foreign RDBM tables.

  my @tags = $adb->field_to_list("Red, Blue, Green");
  my @ids  = $adb->field_to_list("Red, Blue, Green", $path, $info, 3);

=head2 field_to_list($value, [$table_path], [$table_info], [$blk])

Normalizes input values via C<field_to_list> and registers new text strings into the unified unique/dictionary index (C<.unq>) with auto-incrementing numeric IDs (or resolves RDBM foreign keys).

  my @ids = $adb->field_to_list("Red, Blue, Green", $path, $info, 3);

=head2 normalize_sort_key($value, $type, [$length])

Normalizes an input value into a fixed-width byte key for fast monotonic sorting in binary C<.inx> files (C<$blk:keys>):
=over 4
=item * B<num / decimal>: Adds a C<1e12> (1,000,000,000,000) offset for signed float/integer monotonic sorting (C<%020.6f> format).
=item * B<string / ascii>: Converts to ASCII, removes punctuation, truncates to 8 bytes (or C<$length>), and pads with spaces.
=item * B<date>: Converts date expressions to 14-character C<YYYYMMDDHHMMSS> timestamps.
=back

  my $sort_key = $adb->normalize_sort_key("249.90", "num");

=head2 set_slug($table_id, $record, [$write_mode])

Generates a URL-friendly ASCII slug from designated schema title blocks (C<slug_block>) and registers bidirectional mapping in unified C<.slg> (C<0:$rid> -E<gt> Slug and C<1:$slug> -E<gt> Record ID).

  my $slug = $adb->set_slug("catalog_product", \@record, 1);
  # => "kablosuz-bluetooth-kulaklik"

=head2 get_slug($table_id, [$type], @record_or_slug_ids)

Resolves URL slugs or reverse-maps slugs back to record IDs from unified C<.slg>.
=over 4
=item * C<$type = 0>: Returns C<{ record_id =E<gt> slug }> (queries key C<0:$rid>).
=item * C<$type = 1>: Returns C<{ slug =E<gt> record_id }> (queries key C<1:$slug>).
=back

  my $slugs = $adb->get_slug("catalog_product", 0, 101, 102);
  # => { 101 => "kablosuz-kulaklik", 102 => "akilli-saat" }

=head2 rdbm_target($table_info, $blk)

Returns C<($target_table, $target_blk)> if the specified schema block is configured as a relational foreign key (RDBM), or empty list / undef otherwise.

  my ($target_table, $target_blk) = $adb->rdbm_target($schema, 2);

=head2 repeat_fields($table_info, $tableid, @record)

Synchronizes summary blocks from dynamic repeat columns starting at C<$table_info-E<gt>{repeat_start}>:
C<repeat_ids> joins each row's primary ID (C<$_-E<gt>[0]>) with commas;
C<repeat_field> (C<[ [target_blk, sub_idx], ... ]>) writes unique sorted comma-separated values for each mapped sub-field;
C<repeat_search> (C<[target_blk, sub_idx]> or C<[ [target_blk, sub_idx], ... ]>) writes sanitized sorted search words produced by C<get_words($joined, "write", $tableid)>.

=head2 Low-Level Index Maintenance Methods

These methods are called automatically by AmberDB during CRUD operations (C<insert_id>, C<modify_id>, C<delete_id>):

=over 4

=item * C<records_add / records_del> - Updates C<keys>, C<count>, and C<lastid> in primary C<.inx> files.

=item * C<match_add / match_modify / match_del> - Manages exact-match inverted index files (C<.fld>).

=item * C<search_add / search_modify / search_del> - Manages full-text keyword search index files (C<.src>).

=item * C<sort_add / sort_modify / sort_del> - Manages binary pre-sorted record indexes within C<.inx> (C<$blk:keys>).

=back

=head1 AUTHOR

Maruf Çetin <marufcetin@gmail.com>

=head1 LICENSE AND COPYRIGHT

Copyright (C) 2006-2026 Maruf Çetin.

This library is free software; you can redistribute it and/or modify it under the terms of the Artistic License 2.0.

=cut
