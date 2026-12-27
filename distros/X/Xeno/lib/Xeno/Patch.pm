use v5.40;
use experimental qw[class builtin];
#
class Xeno::Patch v0.0.3 {
    use File::Basename qw[dirname];
    use File::Path qw[make_path];
    use File::Spec;
    use Xeno::Util;
    #
    my sub sanitize_rel_path ( $raw, $strip = 1 ) {
        return undef unless defined $raw && $raw ne '' && $raw ne '/dev/null';
        ( my $norm = $raw ) =~ s{\\}{/}g;
        die "Unsafe absolute path in patch: '$raw'\n" if $norm =~ m{\A/} || $norm =~ m{\A[A-Za-z]:};
        my @raw_parts = grep { $_ ne '' && $_ ne '.' } split m{/}, $norm;
        for my $seg (@raw_parts) {
            die "Unsafe traversal '..' in patch path: '$raw'\n" if $seg eq '..';
        }
        my @parts = @raw_parts;
        if ( $strip > 0 ) {
            return undef if @parts <= $strip;
            splice @parts, 0, $strip;
        }
        return undef unless @parts;
        return File::Spec->catfile(@parts);
    }
    my sub parse_diff_path ($header_rest) {
        my $p = trim($header_rest);
        $p =~ s/\t.*\z//;
        if ( $p =~ /\A"(.*)"\z/ ) {
            $p = $1;
        }
        return $p;
    }
    my sub split_lines ($text) {
        return ( [], false ) if !defined($text) || $text eq '';
        ( my $norm = $text ) =~ s/\r\n/\n/g;
        my $has_nl = ( $norm =~ /\n\z/ ) ? true : false;
        my @lines  = split /\n/, $norm, -1;
        pop @lines if $has_nl && @lines && $lines[-1] eq '';
        return ( \@lines, $has_nl );
    }
    my sub find_hunk_position ( $lines, $expected, $hint_idx ) {
        my $need = scalar( $expected->@* );
        return ( $hint_idx <= @$lines ? $hint_idx : scalar(@$lines) ) if $need == 0;
        my $max_start = @$lines - $need;
        return undef if $max_start < 0;
        my sub matches_at ($idx) {
            return false if $idx < 0 || $idx > $max_start;
            for my $j ( 0 .. $need - 1 ) {
                return false if $lines->[ $idx + $j ] ne $expected->[$j];
            }
            return true;
        }
        return $hint_idx if matches_at($hint_idx);
        my $limit = @$lines;
        for my $d ( 1 .. $limit ) {
            return ( $hint_idx + $d ) if matches_at( $hint_idx + $d );
            return ( $hint_idx - $d ) if matches_at( $hint_idx - $d );
        }
        return undef;
    }
    my sub reverse_file_patch ($fp) {
        return {
            old_path => $fp->{new_path},
            new_path => $fp->{old_path},
            hunks    => [
                map {
                    my $h = $_;
                    {   old_start => $h->{new_start},
                        old_count => $h->{new_count},
                        new_start => $h->{old_start},
                        new_count => $h->{old_count},
                        no_eof_nl => $h->{no_eof_nl},
                        ops       => [ map { [ ( $_->[0] eq '+' ? '-' : $_->[0] eq '-' ? '+' : ' ' ), $_->[1] ] } $h->{ops}->@* ]
                    }
                } $fp->{hunks}->@*
            ]
        };
    }

    sub parse ( $class, $diff_text ) {
        die "Patch content must be defined\n" unless defined $diff_text;
        my ($raw_lines) = split_lines($diff_text);
        my @file_patches;
        my $cur;
        my $i = 0;
        my $n = scalar( $raw_lines->@* );
        while ( $i < $n ) {
            my $line = $raw_lines->[$i];
            if ( $line =~ /\Adiff --git\s/ ) {
                push @file_patches, $cur if defined $cur;
                $cur = undef;
                $i++;
                next;
            }
            if ( $line =~ /\A---\s+(.+)\z/ ) {
                my $old_raw = parse_diff_path($1);
                if ( $i + 1 < $n && $raw_lines->[ $i + 1 ] =~ /\A\+\+\+\s+(.+)\z/ ) {
                    my $new_raw = parse_diff_path($1);
                    push @file_patches, $cur if defined $cur;
                    $cur = { old_path => $old_raw, new_path => $new_raw, hunks => [] };
                    $i += 2;
                    next;
                }
            }
            if ( defined($cur) && $line =~ /\A@@\s+-(\d+)(?:,(\d+))?\s+\+(\d+)(?:,(\d+))?\s+@@/ ) {
                my ( $old_start, $old_count, $new_start, $new_count ) = ( $1, $2 // 1, $3, $4 // 1 );
                $i++;
                my ( @ops, $no_eof_nl );
                my $seen_old = 0;
                my $seen_new = 0;
                while ( $i < $n ) {
                    my $hl = $raw_lines->[$i];
                    last if $hl =~ /\A(?:@@ |diff --git )/;
                    last if $hl =~ /\A---\s/ && $seen_old >= $old_count && $seen_new >= $new_count;
                    if ( $hl eq '\ No newline at end of file' ) {
                        $no_eof_nl = true;
                        $i++;
                        next;
                    }
                    my $prefix = length($hl) ? substr( $hl, 0, 1 ) : ' ';
                    my $body   = length($hl) ? substr( $hl, 1 ) : '';
                    if ( $prefix eq ' ' ) {
                        push @ops, [ ' ', $body ];
                        $seen_old++;
                        $seen_new++;
                    }
                    elsif ( $prefix eq '-' ) {
                        push @ops, [ '-', $body ];
                        $seen_old++;
                    }
                    elsif ( $prefix eq '+' ) {
                        push @ops, [ '+', $body ];
                        $seen_new++;
                    }
                    else {
                        last;
                    }
                    $i++;
                    last if $seen_old >= $old_count && $seen_new >= $new_count && ( $i >= $n || $raw_lines->[$i] ne '\ No newline at end of file' );
                }
                push $cur->{hunks}->@*,
                    {
                    old_start => int($old_start),
                    old_count => int($old_count),
                    new_start => int($new_start),
                    new_count => int($new_count),
                    ops       => \@ops,
                    no_eof_nl => $no_eof_nl // false
                    };
                next;
            }
            $i++;
        }
        push @file_patches, $cur if defined $cur;
        return \@file_patches;
    }

    sub apply_text ( $class, $diff_text, $target_dir, %opts ) {
        die qq[Target directory '$target_dir' does not exist\n] unless defined $target_dir && -d $target_dir;
        my $strip        = $opts{strip} // 1;
        my $file_patches = $class->parse($diff_text);
        $file_patches = [ map { reverse_file_patch($_) } @$file_patches ] if $opts{reverse};
        die qq[No valid unified diff hunks found in patch\n] unless @$file_patches;
        my @modified;
        for my $fp (@$file_patches) {
            my $is_create = ( $fp->{old_path} eq '/dev/null' );
            my $is_delete = ( $fp->{new_path} eq '/dev/null' );
            my $rel       = $is_create ? sanitize_rel_path( $fp->{new_path}, $strip ) : sanitize_rel_path( $fp->{old_path}, $strip );
            die qq[Could not resolve target path in patch\n] unless defined $rel;
            my $abs_path = File::Spec->catfile( $target_dir, $rel );
            die qq[Refusing to patch symlink '$abs_path'\n] if -l $abs_path;
            my ( $lines, $has_nl ) = ( [], false );
            if ( !$is_create ) {
                die qq[Patch target file '$abs_path' does not exist\n] unless -f $abs_path;
                my $raw = Xeno::Util::read_bytes($abs_path);
                ( $lines, $has_nl ) = split_lines($raw);
            }
            else {
                $has_nl = true;
            }
            my $delta = 0;
            for my $hunk ( $fp->{hunks}->@* ) {
                my ( @expected_old, @new_lines );
                for my $op ( $hunk->{ops}->@* ) {
                    my ( $kind, $txt ) = @$op;
                    push @expected_old, $txt if $kind eq ' ' || $kind eq '-';
                    push @new_lines,    $txt if $kind eq ' ' || $kind eq '+';
                }
                my $hint = ( $hunk->{old_start} > 0 ? $hunk->{old_start} - 1 : 0 ) + $delta;
                my $pos  = find_hunk_position( $lines, \@expected_old, $hint );
                die "Failed to apply patch hunk at $rel:$hunk->{old_start}\n" unless defined $pos;
                splice @$lines, $pos, scalar(@expected_old), @new_lines;
                $delta += scalar(@new_lines) - scalar(@expected_old);
                $has_nl = false if $hunk->{no_eof_nl};
            }
            if ( $is_delete && @$lines == 0 ) {
                unlink $abs_path or die "Failed to delete '$abs_path': $!\n";
            }
            else {
                my $pdir = dirname($abs_path);
                make_path($pdir) unless -d $pdir;
                Xeno::Util::write_bytes( $abs_path, join( "\n", @$lines ) . ( $has_nl && @$lines ? "\n" : '' ) );
            }
            push @modified, $rel;
        }
        return @modified;
    }

    sub apply_file ( $class, $patch_file, $target_dir, %opts ) {
        return $class->apply_text( Xeno::Util::read_bytes($patch_file), $target_dir, %opts );
    }
};
#
1;
