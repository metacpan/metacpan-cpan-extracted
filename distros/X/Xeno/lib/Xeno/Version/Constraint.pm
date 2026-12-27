use v5.40;
use experimental 'class';
class Xeno::Version::Constraint v0.0.3 {
    use overload
        '""' => sub ( $self, @ ) { $self->raw },
    fallback => true;
    field $raw      : param : reader;
    field $git_ref  : param : reader = undef;
    field $branches : param = [];
    method is_ref ()   { defined $git_ref }
    method branches () { $branches->@* }
    my sub make_core_ver (@nums) { Xeno::Version->parse( join( '.', @nums ) ) }
    my sub expand_wildcard ( $vstr, $orig ) {
        my @segs = split /\./, $vstr;
        my $wild = pop @segs;
        die "Invalid wildcard '$vstr' in '$orig'\n" if $wild !~ /\A(?:\*|x)\z/i || grep {/\D/} @segs;
        my @low  = map { int($_) } @segs;
        my @high = @low;
        $high[-1]++;
        return ( { op => '>=', ver => make_core_ver( @low, 0 ) }, { op => '<', ver => make_core_ver(@high) } );
    }
    my sub expand_caret ($v) {
        my @nums     = map { $_->[0] } $v->core;
        my $bump_idx = $#nums;
        for my $i ( 0 .. $#nums ) {
            if ( $nums[$i] > 0 ) {
                $bump_idx = $i;
                last;
            }
        }
        my @high = @nums[ 0 .. $bump_idx ];
        $high[$bump_idx]++;
        push @high, 0 while @high < 3;
        return ( { op => '>=', ver => $v }, { op => '<', ver => make_core_ver(@high) } );
    }
    my sub expand_tilde ($v) {
        my @nums     = map { $_->[0] } $v->core;
        my $bump_idx = @nums > 2 ? @nums - 2 : @nums - 1;
        my @high     = @nums[ 0 .. $bump_idx ];
        $high[$bump_idx]++;
        push @high, 0 while @high < 3;
        return ( { op => '>=', ver => $v }, { op => '<', ver => make_core_ver(@high) } );
    }
    my sub parse_branch ( $branch_str, $orig ) {
        my @terms;
        my $allow_pre = false;
        my @chunks    = map { trim($_) } split /,/, $branch_str, -1;
        for my $chunk (@chunks) {
            die "Empty ',' clause in version constraint '$orig'\n" if $chunk eq '';
            my $pos = 0;
            my $len = length($chunk);
            while ( $pos < $len ) {
                if ( substr( $chunk, $pos ) =~ /\A(\s+)/ ) {
                    $pos += length($1);
                    next;
                }
                if ( substr( $chunk, $pos ) =~ /\A(latest|x|\*)(?=\s|\z)/i ) {
                    push @terms, { op => '*', ver => undef };
                    $pos += length($1);
                    next;
                }
                if ( substr( $chunk, $pos ) =~ /\A(!=|>=|<=|=|>|<|\^|~)?\s*([^\s,]+)/ ) {
                    my ( $op, $vstr ) = ( $1 // '', $2 );
                    $pos += $+[0];
                    if ( $op eq '' && $vstr =~ /\A(?:\d+\.)+(?:\*|x)\z/i ) {
                        push @terms, expand_wildcard( $vstr, $orig );
                    }
                    elsif ( $op eq '^' ) {
                        my $v = Xeno::Version->parse($vstr);
                        $allow_pre = true if $v->is_prerelease;
                        push @terms, expand_caret($v);
                    }
                    elsif ( $op eq '~' ) {
                        my $v = Xeno::Version->parse($vstr);
                        $allow_pre = true if $v->is_prerelease;
                        push @terms, expand_tilde($v);
                    }
                    else {
                        my $v = Xeno::Version->parse($vstr);
                        $allow_pre = true if $v->is_prerelease;
                        push @terms, { op => ( $op eq '' ? '=' : $op ), ver => $v };
                    }
                    next;
                }
                die "Invalid comparator near '" . substr( $chunk, $pos ) . "' in '$orig'\n";
            }
        }
        return { terms => \@terms, allow_pre => $allow_pre };
    }
    my sub term_matches ( $term, $ver ) {
        my $op = $term->{op};
        return true if $op eq '*';
        my $cmp = Xeno::Version::compare( $ver, $term->{ver} );
        return $cmp == 0 if $op eq '=';
        return $cmp != 0 if $op eq '!=';
        return $cmp > 0  if $op eq '>';
        return $cmp >= 0 if $op eq '>=';
        return $cmp < 0  if $op eq '<';
        return $cmp <= 0 if $op eq '<=';
        die "Unknown op '$op'\n";
    }

    sub parse ( $class, $expr ) {
        die "Version constraint must be a non-empty string\n" unless defined $expr && $expr =~ /\S/;
        my $orig = $expr;
        my $s    = trim($expr);
        return $class->new( raw => $orig, git_ref => $1 ) if $s =~ /\A#(\S+)\z/;
        my @branches;
        for my $branch_str ( split /\s*\|\|\s*/, $s, -1 ) {
            $branch_str = trim($branch_str);
            die "Empty '||' branch in version constraint '$orig'\n" if $branch_str eq '';
            push @branches, parse_branch( $branch_str, $orig );
        }
        return $class->new( raw => $orig, branches => \@branches );
    }

    method satisfies ($candidate) {
        return "$candidate" eq $git_ref || "$candidate" eq "#$git_ref" if $self->is_ref;
        my $ver = $candidate isa Xeno::Version ? $candidate : Xeno::Version->parse($candidate);
        for my $branch ( $branches->@* ) {
            next if $ver->is_prerelease && !$branch->{allow_pre};
            my $ok = true;
            for my $term ( $branch->{terms}->@* ) {
                if ( !term_matches( $term, $ver ) ) {
                    $ok = false;
                    last;
                }
            }
            return true if $ok;
        }
        return false;
    }
    my sub ver_key ($v) {
        return '' unless defined $v;
        my @c = $v->core;
        pop @c while @c > 1 && $c[-1][0] == 0 && $c[-1][1] eq '';
        my $core_k = join '.', map { $_->[0] . $_->[1] } @c;
        my @pre    = $v->prerelease;
        return @pre ? "$core_k-" . join( '.', @pre ) : $core_k;
    }
    my sub term_key ($t) {
        return '*' if $t->{op} eq '*';
        return $t->{op} . ':' . ver_key( $t->{ver} );
    }
    my sub branch_key ($b) {
        my %seen;
        my @tkeys = sort grep { !$seen{$_}++ } map { term_key($_) } $b->{terms}->@*;
        return ( $b->{allow_pre} ? '1' : '0' ) . '|' . join( ',', @tkeys );
    }
    my sub dedup_terms (@terms) {
        my %seen;
        my @out;
        for my $t (@terms) {
            my $tk = term_key($t);
            next if $seen{$tk}++;
            push @out, $t;
        }
        return @out;
    }
    my sub branch_is_satisfiable ($b) {
        my ( $low_v, $low_inc, $high_v, $high_inc );
        my @ne_vers;
        for my $t ( $b->{terms}->@* ) {
            my $op = $t->{op};
            my $v  = $t->{ver};
            next if $op eq '*';
            if ( $op eq '!=' ) {
                push @ne_vers, $v;
                next;
            }
            if ( $op eq '=' || $op eq '>=' || $op eq '>' ) {
                my $inc = ( $op eq '=' || $op eq '>=' ) ? 1 : 0;
                if ( !defined $low_v ) {
                    ( $low_v, $low_inc ) = ( $v, $inc );
                }
                else {
                    my $c = Xeno::Version::compare( $v, $low_v );
                    if ( $c > 0 || ( $c == 0 && !$inc ) ) {
                        ( $low_v, $low_inc ) = ( $v, $inc );
                    }
                }
            }
            if ( $op eq '=' || $op eq '<=' || $op eq '<' ) {
                my $inc = ( $op eq '=' || $op eq '<=' ) ? 1 : 0;
                if ( !defined $high_v ) {
                    ( $high_v, $high_inc ) = ( $v, $inc );
                }
                else {
                    my $c = Xeno::Version::compare( $v, $high_v );
                    if ( $c < 0 || ( $c == 0 && !$inc ) ) {
                        ( $high_v, $high_inc ) = ( $v, $inc );
                    }
                }
            }
        }
        if ( defined $low_v && defined $high_v ) {
            my $c = Xeno::Version::compare( $low_v, $high_v );
            return false if $c > 0;
            if ( $c == 0 ) {
                return false if !$low_inc || !$high_inc;
                return false if $low_v->is_prerelease && !$b->{allow_pre};
                for my $nv (@ne_vers) {
                    return false if Xeno::Version::compare( $low_v, $nv ) == 0;
                }
            }
        }
        return true;
    }

    method canonical_signature () {
        return "ref:$git_ref" if $self->is_ref;
        my %seen;
        my @bkeys = sort grep { !$seen{$_}++ } map { branch_key($_) } $branches->@*;
        return join( ' || ', @bkeys );
    }

    method equals ($other) {
        return false unless defined $other;
        my $rhs = $other isa Xeno::Version::Constraint ? $other : __CLASS__->parse($other);
        return $self->canonical_signature eq $rhs->canonical_signature;
    }

    method is_satisfiable () {
        return true if $self->is_ref;
        for my $b ( $branches->@* ) {
            return true if branch_is_satisfiable($b);
        }
        return false;
    }
    my sub format_branches (@brs) {
        my @parts;
        for my $b (@brs) {
            my @ts = map { $_->{op} eq '*' ? '*' : ( $_->{op} eq '=' ? '' : $_->{op} ) . $_->{ver}->raw } $b->{terms}->@*;
            push @parts, join( ', ', @ts );
        }
        return join( ' || ', @parts );
    }

    method and ($other) {
        my $rhs = $other isa Xeno::Version::Constraint ? $other : __CLASS__->parse($other);
        if ( $self->is_ref || $rhs->is_ref ) {
            die "Cannot intersect incompatible git refs\n" unless $self->is_ref && $rhs->is_ref && $git_ref eq $rhs->git_ref;
            return $self;
        }
        return $self if $self->equals($rhs);
        my %seen_b;
        my ( @merged, @sat );
        for my $b1 ( $branches->@* ) {
            for my $b2 ( $rhs->branches ) {
                my @terms = dedup_terms( $b1->{terms}->@*, $b2->{terms}->@* );
                my $cand  = { terms => \@terms, allow_pre => ( $b1->{allow_pre} || $b2->{allow_pre} ) ? true : false };
                my $bk    = branch_key($cand);
                next if $seen_b{$bk}++;
                push @merged, $cand;
                push @sat,    $cand if branch_is_satisfiable($cand);
            }
        }
        my @final = @sat ? @sat : @merged;
        my $res   = __CLASS__->new( raw => format_branches(@final), branches => \@final );
        return $self if $res->equals($self);
        return $res;
    }

    method select_best (@candidates) {
        my @parsed = map { $_ isa Xeno::Version ? $_ : Xeno::Version->parse($_) } grep { $self->satisfies($_) } @candidates;
        return undef unless @parsed;
        return ( sort { Xeno::Version::compare( $b, $a ) } @parsed )[0];
    }
};
#
1;
