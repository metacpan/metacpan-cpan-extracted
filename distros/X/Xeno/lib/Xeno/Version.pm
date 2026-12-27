use v5.40;
use experimental 'class';
class Xeno::Version v0.0.3 {
    use Xeno::Version::Constraint v0.0.1;
    use overload
        '""' => sub ( $self, @ ) { $self->raw },
    '<=>'    => sub ( $a, $b, $swap ) { $swap ? compare( $b, $a ) : compare( $a, $b ) },
    'cmp'    => sub ( $a, $b, $swap ) { $swap ? compare( $b, $a ) : compare( $a, $b ) },
    fallback => true;
    #
    field $raw  : param : reader;
    field $core : param;
    field $pre  : param = [];
    #
    method core ()          { $core->@* }
    method prerelease ()    { $pre->@* }
    method is_prerelease () { scalar( $pre->@* ) > 0 }
    #
    my sub cmp_pre_tok ( $a, $b ) {
        my $a_num = $a =~ /\A\d+\z/;
        my $b_num = $b =~ /\A\d+\z/;
        return $a <=> $b if $a_num  && $b_num;
        return -1        if $a_num  && !$b_num;    # SemVer: numeric < alphanumeric
        return 1         if !$a_num && $b_num;
        return $a cmp $b;
    }

    sub parse ( $class, $str ) {
        return $str if $str isa Xeno::Version;
        die "Version must be a non-empty string\n" unless defined $str && $str =~ /\S/;
        my $orig = $str;
        my $s    = trim($str);
        $s =~ s/\A[vV](?=\d)//;                    # strip leading 'v' in v1.2.3
        $s =~ s/\+.*\z//;                          # strip SemVer build metadata
        my ( $core_str, $pre_str ) = split /-/, $s, 2;
        die "Invalid version '$orig'\n" unless defined $core_str && $core_str ne '';
        my @core;

        for my $seg ( split /\./, $core_str, -1 ) {
            if ( $seg =~ /\A(\d+)([A-Za-z]*)\z/ ) {
                push @core, [ int($1), lc($2) ];
            }
            else {
                die "Invalid version segment '$seg' in '$orig'\n";
            }
        }
        my @pre;
        if ( defined $pre_str && $pre_str ne '' ) {
            for my $dot_part ( split /\./, $pre_str ) {
                while ( $dot_part =~ /(\d+|[A-Za-z]+|[^A-Za-z0-9]+)/g ) {
                    my $tok = $1;
                    push @pre, $tok =~ /\A\d+\z/ ? int($tok) : lc($tok);
                }
            }
        }
        return $class->new( raw => $orig, core => \@core, pre => \@pre );
    }

    sub normalize_distro ( $class, $str ) {
        return undef unless defined $str && $str =~ /\S/;
        my $clean = trim($str);
        $clean =~ s/\A\d+://;                                                          # epoch (e.g. 1:)
        $clean =~ s/[+~](?:dfsg|ds|repack|git|svn|hg)[^-]*//i;
        $clean =~ s/-(?!(?:alpha|beta|rc|pre|dev)\b)(?:r?\d+[A-Za-z0-9.+_~]*)\z//i;    # distro/RPM/apk rev
        $clean =~ s/~(?=(?:alpha|beta|rc|pre|dev)\b)/-/ig;
        return $clean;
    }

    sub compare ( $a, $b ) {
        my $va  = $a isa Xeno::Version ? $a : __PACKAGE__->parse($a);
        my $vb  = $b isa Xeno::Version ? $b : __PACKAGE__->parse($b);
        my @ca  = $va->core;
        my @cb  = $vb->core;
        my $max = @ca > @cb ? @ca : @cb;
        for my $i ( 0 .. $max - 1 ) {
            my $sa  = $ca[$i] // [ 0, '' ];
            my $sb  = $cb[$i] // [ 0, '' ];
            my $cmp = ( $sa->[0] <=> $sb->[0] ) || ( $sa->[1] cmp $sb->[1] );
            return $cmp if $cmp != 0;
        }
        my @pa = $va->prerelease;
        my @pb = $vb->prerelease;
        return 0  if !@pa && !@pb;
        return -1 if @pa  && !@pb;    # prerelease < release
        return 1  if !@pa && @pb;
        my $pmax = @pa > @pb ? @pa : @pb;
        for my $i ( 0 .. $pmax - 1 ) {
            return -1 if $i >= @pa;
            return 1  if $i >= @pb;
            my $cmp = cmp_pre_tok( $pa[$i], $pb[$i] );
            return $cmp if $cmp != 0;
        }
        return 0;
    }
};
#
1
