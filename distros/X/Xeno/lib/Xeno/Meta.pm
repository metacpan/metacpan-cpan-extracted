use v5.40;
use experimental qw[class builtin];
#
class Xeno::Meta v0.0.3 {
    use File::Basename qw[dirname];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Spec;
    use Xeno::Util;
    #
    field $schema_version : param : reader = 1;
    field $xeno_dir       : param : reader = undef;
    field $base_dir       : param : reader = '.';
    field $requires       : param = [];
    field $requires_tool  : param = [];
    #
    ADJUST {
        die "Unsupported x_xeno schema_version '$schema_version'\n"
            unless defined $schema_version && $schema_version =~ /\A\d+\z/ && $schema_version >= 1;
        die "x_xeno 'requires' must be an ARRAY ref\n"      unless ref($requires) eq 'ARRAY';
        die "x_xeno 'requires_tool' must be an ARRAY ref\n" unless ref($requires_tool) eq 'ARRAY';
        if ( defined $xeno_dir && $xeno_dir ne '' && !File::Spec->file_name_is_absolute($xeno_dir) ) {
            $xeno_dir = File::Spec->canonpath( File::Spec->catdir( $base_dir, $xeno_dir ) );
        }
    }
    my sub eval_when ( $when, $target_abi, $host_abi ) {
        return true                              unless defined $when;
        die "x_xeno 'when' must be a HASH ref\n" unless ref($when) eq 'HASH';
        if ( defined( my $plat_spec = $when->{plat} // $when->{os} ) ) {
            my @plats = ref($plat_spec) eq 'ARRAY' ? $plat_spec->@* : ($plat_spec);
            return false unless $target_abi->is_plat(@plats);
        }
        if ( defined $when->{arch} ) {
            my @archs = ref( $when->{arch} ) eq 'ARRAY' ? $when->{arch}->@* : ( $when->{arch} );
            return false unless $target_abi->is_arch(@archs);
        }
        if ( defined $when->{libc} ) {
            my @libcs = ref( $when->{libc} ) eq 'ARRAY' ? $when->{libc}->@* : ( $when->{libc} );
            return false unless grep { lc($_) eq $target_abi->libc } @libcs;
        }
        if ( defined $when->{linkage} ) {
            return false unless lc( $when->{linkage} ) eq $target_abi->linkage;
        }
        if ( defined $when->{cross} ) {
            return false if !!$target_abi->is_cross($host_abi) != !!$when->{cross};
        }
        return true;
    }
    my sub filter_entries ( $entries, $target_abi, $host_abi ) {
        my @specs;
        for my $entry (@$entries) {
            if ( !ref($entry) ) {
                push @specs, Xeno::Spec->parse($entry);
            }
            elsif ( ref($entry) eq 'HASH' ) {
                die "x_xeno entry HASH must contain 'spec'\n" unless defined $entry->{spec} && $entry->{spec} ne '';
                next                                          unless eval_when( $entry->{when}, $target_abi, $host_abi );
                push @specs, Xeno::Spec->parse( $entry->{spec} );
            }
            else {
                die "Invalid x_xeno entry (expected string or HASH ref)\n";
            }
        }
        return @specs;
    }

    sub find_meta ( $class, $dir = '.' ) {
        for my $fname (qw[META.json MYMETA.json]) {
            my $p = File::Spec->catfile( $dir, $fname );
            return $p if -f $p;
        }
        return undef;
    }

    sub from_hash ( $class, $meta_hash, %opts ) {
        die "META data must be a HASH ref\n" unless ref($meta_hash) eq 'HASH';
        return undef                         unless exists $meta_hash->{x_xeno};
        my $x = $meta_hash->{x_xeno};
        die "META 'x_xeno' must be a HASH ref\n" unless ref($x) eq 'HASH';
        return $class->new(
            schema_version => $x->{schema_version} // 1,
            xeno_dir       => $x->{xeno_dir},
            base_dir       => $opts{base_dir}     // '.',
            requires       => $x->{requires}      // [],
            requires_tool  => $x->{requires_tool} // []
        );
    }

    sub from_file ( $class, $path ) {
        die "META file '$path' does not exist\n" unless defined $path && -f $path;
        my $hash = Xeno::Util::read_json($path);
        return $class->from_hash( $hash, base_dir => dirname($path) );
    }
    method requires_raw ()      { $requires->@* }
    method requires_tool_raw () { $requires_tool->@* }

    method resolve_specs ( $target_abi = undef, %opts ) {
        my $host_abi = $opts{host_abi} // Xeno::ABI->host_abi;
        $target_abi //= $host_abi;
        return {
            requires      => [ filter_entries( $requires,      $target_abi, $host_abi ) ],
            requires_tool => [ filter_entries( $requires_tool, $target_abi, $host_abi ) ],
            xeno_dir      => $xeno_dir,
            base_dir      => $base_dir
        };
    }

    method all_specs ( $target_abi = undef, %opts ) {
        my $res = $self->resolve_specs( $target_abi, %opts );
        return ( $res->{requires}->@*, $res->{requires_tool}->@* );
    }
};
#
1;
