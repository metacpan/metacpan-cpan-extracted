use v5.40;
use experimental qw[builtin class];
class Xeno::Spec v0.0.3 {
    use builtin qw[blessed is_bool];
    use Xeno::Version ();
    use overload
        '""' => sub ( $self, @ ) { $self->to_string },
    fallback => true;
    #
    my $RE_PROVIDER = qr/\A[A-Za-z_][A-Za-z0-9_-]*\z/;
    my $RE_NAME     = qr/\A(?:\@[A-Za-z0-9_][A-Za-z0-9._-]*\/[A-Za-z0-9_][A-Za-z0-9._+:\/-]*|[A-Za-z0-9_][A-Za-z0-9._+:\/-]*)\z/;
    my $RE_OPT_KEY  = qr/\A[A-Za-z_][A-Za-z0-9_-]*\z/;
    #
    field $provider   : param : reader = undef;
    field $name       : param : reader;
    field $version    : param : reader = undef;
    field $options    : param = {};
    field $components : param = [];
    #
    ADJUST {
        if ( defined $provider ) {
            die "Invalid provider name '$provider'\n" unless $provider =~ $RE_PROVIDER;
            $provider = lc($provider);
        }
        die "Invalid package name '" . ( $name // '' ) . "'\n" unless defined $name && $name =~ $RE_NAME;
        $version = Xeno::Version::Constraint->parse($version) if defined $version && !( $version isa Xeno::Version::Constraint );
        for my ( $k, $v )( $options->%* ) {
            die "Invalid option name '$k'\n" unless $k =~ $RE_OPT_KEY;
        }
    }
    my sub unquote_value ( $val, $full_input ) {
        $val = trim($val);
        if ( $val =~ /\A"(.*)"\z/s ) {
            my $inner = $1;
            $inner =~ s/\\(["\\])/$1/g;
            return $inner;
        }
        if ( $val =~ /\A'(.*)'\z/s ) {
            return $1;
        }
        die "Invalid unquoted option value '$val' in '$full_input'\n" if $val eq '' || $val =~ /[\s\[\],]/;
        return $val;
    }
    my sub split_option_tokens ( $str, $full_input ) {
        my @tokens;
        my $cur   = '';
        my $quote = undef;
        my $len   = length($str);
        for ( my $i = 0; $i < $len; $i++ ) {
            my $ch = substr( $str, $i, 1 );
            if ( defined $quote ) {
                if ( $ch eq '\\' && $quote eq '"' && $i + 1 < $len ) {
                    $cur .= $ch . substr( $str, ++$i, 1 );
                    next;
                }
                $quote = undef if $ch eq $quote;
                $cur .= $ch;
            }
            else {
                if ( $ch eq '"' || $ch eq "'" ) {
                    $quote = $ch;
                    $cur .= $ch;
                }
                elsif ( $ch eq ',' ) {
                    $cur = trim($cur);
                    die "Empty option entry in '$full_input'\n" if $cur eq '';
                    push @tokens, $cur;
                    $cur = '';
                }
                else {
                    $cur .= $ch;
                }
            }
        }
        $cur = trim($cur);
        die "Trailing comma / empty option entry in '$full_input'\n" if $cur eq '';
        push @tokens, $cur;
        return @tokens;
    }
    my sub parse_option_block ( $block, $full_input ) {
        my $len = length($block);
        die "Option block must start with '[' in '$full_input'\n" unless substr( $block, 0, 1 ) eq '[';
        my $i     = 1;
        my $quote = undef;
        my $end   = undef;
        while ( $i < $len ) {
            my $ch = substr( $block, $i, 1 );
            if ( defined $quote ) {
                if ( $ch eq '\\' && $quote eq '"' && $i + 1 < $len ) {
                    $i += 2;
                    next;
                }
                $quote = undef if $ch eq $quote;
            }
            else {
                if ( $ch eq '"' || $ch eq "'" ) {
                    $quote = $ch;
                }
                elsif ( $ch eq ']' ) {
                    $end = $i;
                    last;
                }
            }
            $i++;
        }
        die "Unclosed option list '[' in spec '$full_input'\n" unless defined $end;
        die "Unexpected trailing characters after ']' in spec '$full_input'\n" if $end != $len - 1;
        my $inner = trim( substr( $block, 1, $end - 1 ) );
        return () if $inner eq '';
        my %parsed;
        for my $tok ( split_option_tokens( $inner, $full_input ) ) {
            if ( $tok =~ /\A\+(.+)\z/ ) {
                my $k = $1;
                die "Invalid option name '$k' in '$full_input'\n" unless $k =~ $RE_OPT_KEY;
                $parsed{$k} = true;
            }
            elsif ( $tok =~ /\A-(.+)\z/ ) {
                my $k = $1;
                die "Invalid option name '$k' in '$full_input'\n" unless $k =~ $RE_OPT_KEY;
                $parsed{$k} = false;
            }
            elsif ( $tok =~ /\A([^=]+)=(.*)\z/s ) {
                my ( $k, $v ) = ( $1, $2 );
                $k = trim($k);
                die "Invalid option name '$k' in '$full_input'\n" unless $k =~ $RE_OPT_KEY;
                $parsed{$k} = unquote_value( $v, $full_input );
            }
            else {
                die "Malformed option token '$tok' in '$full_input' (expected +flag, -flag, or key=val)\n";
            }
        }
        return %parsed;
    }

    sub parse ( $class, $input, %overrides ) {
        die "Spec must be a non-empty string\n" unless defined $input && $input =~ /\S/;
        my $str  = trim($input);
        my $head = $str;
        my %opts;
        if ( ( my $bidx = index( $str, '[' ) ) >= 0 ) {
            $head = trim( substr( $str, 0, $bidx ) );
            %opts = parse_option_block( substr( $str, $bidx ), $input );
        }
        elsif ( index( $str, ']' ) >= 0 ) {
            die "Unexpected ']' without matching '[' in spec '$input'\n";
        }
        die "Missing package name in spec '$input'\n" if $head eq '';
        my ( $prov, $rest ) = ( undef, $head );
        if ( $head =~ /\A([^:]*)::(.*)\z/s ) {
            ( $prov, $rest ) = ( $1, $2 );
            die "Invalid provider name '$prov'\n" if $prov eq '';
        }
        die "Missing package name in spec '$input'\n" if $rest =~ m{\A\@[^/]*\z};
        #
        my @parsed_components;
        my ( $pkg_name, $ver_str );
        if ( $rest =~ /\A(\@?[^@]+)\@(.*)\z/s ) {
            ( $pkg_name, $ver_str ) = ( $1, $2 );
            die "Empty version expression after '\@' in spec '$input'\n" if $ver_str eq '';
        }
        else {
            $pkg_name = $rest;
        }
        my %NO_SLASH_COMP = map { $_ => true } qw[github git clib go conan];
        if ( $pkg_name =~ m{\A([^/]+)/([^/]+)\z} && !$NO_SLASH_COMP{ lc( $prov // '' ) } && $pkg_name !~ /\A\@/ && $1 !~ /\./ ) {
            $pkg_name = $1;
            push @parsed_components, split( /[,+]/, $2 );
        }
        push @parsed_components, split( /,/, delete $opts{components} ) if exists $opts{components};
        push @parsed_components, split( /,/, delete $opts{component} )  if exists $opts{component};
        #
        die "Invalid package name '$pkg_name' in spec '$input'\n" if $pkg_name =~ m{/\z};
        my %seen_comp;
        @parsed_components = grep { defined && $_ ne '' && !$seen_comp{$_}++ } @parsed_components;
        my $spec = $class->new( provider => $prov, name => $pkg_name, version => $ver_str, options => \%opts, components => \@parsed_components );
        return %overrides ? $spec->with_overrides(%overrides) : $spec;
    }
    method version_string ()   { defined $version ? $version->raw : undef }
    method options ()          { +{ $options->%* } }
    method option ($k)         { $options->{$k} }
    method has_provider ()     { defined $provider }
    method has_version ()      { defined $version }
    method has_options ()      { scalar( keys $options->%* ) > 0 }
    method components ()       { $components->@* }
    method has_components ()   { scalar( $components->@* ) > 0 }
    method component_string () { join( ',', $components->@* ) }

    method matches_version ($candidate) {
        return true unless defined $version;
        return $version->satisfies($candidate);
    }

    method with_overrides (%ov) {
        my $new_prov = defined $ov{provider} ? $ov{provider} : $provider;
        my $new_ver  = $version;
        if ( defined $ov{version} ) {
            my $ov_c = $ov{version} isa Xeno::Version::Constraint ? $ov{version} : Xeno::Version::Constraint->parse( $ov{version} );
            $new_ver = defined $new_ver ? $new_ver->and($ov_c) : $ov_c;
        }
        my %merged = $options->%*;
        for my $w ( ref( $ov{with} ) eq 'ARRAY' ? $ov{with}->@* : defined( $ov{with} ) ? split( /,/, $ov{with} ) : () ) {
            $merged{$w} = true if $w ne '';
        }
        for my $wo ( ref( $ov{without} ) eq 'ARRAY' ? $ov{without}->@* : defined( $ov{without} ) ? split( /,/, $ov{without} ) : () ) {
            $merged{$wo} = false if $wo ne '';
        }
        if ( defined $ov{opts} ) {
            for my ( $k, $v )( $ov{opts}->%* ) {
                $merged{$k} = $v;
            }
        }
        my $new_comp = defined $ov{components} ? [ ( ref( $ov{components} ) eq 'ARRAY' ? $ov{components}->@* : split( /,/, $ov{components} ) ) ] :
            [ $components->@* ];
        return blessed($self)->new( provider => $new_prov, name => $name, version => $new_ver, options => \%merged, components => $new_comp );
    }

    method to_string () {
        my $out = '';
        $out .= "${provider}::" if defined $provider;
        $out .= $name;
        $out .= '/' . join( ',', $components->@* ) if $components->@*;
        $out .= '@' . $version->raw                if defined $version;
        if ( my @keys = sort keys $options->%* ) {
            my @parts;
            for my $k (@keys) {
                my $v = $options->{$k};
                if ( is_bool($v) ) {
                    push @parts, ( $v ? '+' : '-' ) . $k;
                }
                elsif ( defined $v && $v ne '' && $v =~ /\A[A-Za-z0-9_.\/:\@+-]+\z/ ) {
                    push @parts, "$k=$v";
                }
                else {
                    my $escaped = ( $v // '' ) =~ s/([\\"])/\\$1/gr;
                    push @parts, qq{$k="$escaped"};
                }
            }
            $out .= '[' . join( ',', @parts ) . ']';
        }
        return $out;
    }
};
#
1;
