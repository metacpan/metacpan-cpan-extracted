use v5.40;
use experimental qw[builtin];
#
package xenofile v0.0.3 {
    use Digest::SHA    qw[sha256_hex];
    use File::Basename qw[basename dirname];
    use File::Spec;
    use Xeno;
    use Xeno::Recipe;
    use Xeno::Util;
    use Xeno::Version;
    #
    require builtin;
    require feature;
    require strict;
    require warnings;
    #
    my $STANDALONE;
    my $DSL_RAN = false;
    #
    my sub _default_name ($abs_path) {
        my $base = basename($abs_path);
        my ($n) = $base =~ /\A(.+?)(?:\.pl)?\z/;
        if ( defined $n && $n eq 'xenofile' ) {
            my $dir = basename( dirname($abs_path) );
            $n = $dir if defined $dir && $dir ne '' && $dir ne '.';
        }
        return $n;
    }
    my sub _same_path ( $a, $b ) {
        my $ca = File::Spec->canonpath($a);
        my $cb = File::Spec->canonpath($b);
        return Xeno::Util::is_windows_os($^O) ? ( lc($ca) eq lc($cb) ) : ( $ca eq $cb );
    }
    my sub _parse_standalone_argv (@argv) {
        my ( @global, @cmd );
        my $subcmd = 'install';
        my ( $help, $no_install, $skip_unsupported ) = ( false, false, false );
        while (@argv) {
            my $arg = shift @argv;
            if ( $arg eq '--help' || $arg eq '-h' ) {
                $help = true;
            }
            elsif ( $arg eq '--no-install' ) {
                $no_install = true;
            }
            elsif ( $arg eq '--skip-unsupported' ) {
                $skip_unsupported = true;
            }
            elsif ( $arg eq '--info' ) {
                $subcmd = 'info';
            }
            elsif ( $arg eq '--test' ) {
                $subcmd = 'test';
            }
            elsif ( $arg =~ /\A--(?:abi|plat|arch|linkage)=/ || $arg =~ /\A--(?:no-)?(?:system|color)\z/ ) {
                push @global, $arg;
            }
            elsif ( $arg =~ /\A--(?:abi|plat|arch|linkage)\z/ && @argv ) {
                push @global, $arg, shift @argv;
            }
            else {
                push @cmd, $arg;
            }
        }
        return ( $help, $no_install, $skip_unsupported, $subcmd, \@global, \@cmd );
    }

    sub import ( $class, @args ) {
        my ( $pkg, $file ) = caller(0);
        strict->import;
        warnings->import;
        feature->import(':5.40');
        builtin->import(':5.40');

        # Inside Xeno::Recipe->load_file(), DSL subs & $CURRENT_DEF are already set up
        return if defined $Xeno::Recipe::CURRENT_DEF;
        my $abs_file = defined $file && -e $file ? File::Spec->rel2abs($file) : $file;
        my $abs_zero = defined $0    && -e $0    ? File::Spec->rel2abs($0)    : $0;
        my $base_dir = defined $abs_file ? dirname($abs_file) : '.';
        Xeno::Recipe->install_dsl( $pkg, $base_dir );
        if ( !$STANDALONE &&
            $pkg eq 'main'              &&
            ${^GLOBAL_PHASE} eq 'START' &&
            defined $abs_file           &&
            defined $abs_zero           &&
            _same_path( $abs_file, $abs_zero ) ) {
            no strict 'refs';
            no warnings 'redefine';
            for my $fn (
                qw[name description homepage license authors author kind github git_url set_sourcedir
                set_policy driver add_schemes set_base add_urls add_configs add_config add_version
                add_versions add_versionfiles add_deps add_tool_deps add_recommends add_conflicts
                add_extsources add_patches add_component add_components default_components
                add_cmake_args add_syslinks add_frameworks add_cflags add_cxxflags add_cxflags
                add_defines add_ldflags add_includedirs add_links add_linkgroups add_linkorders
                on_load on_component on_source on_download on_check on_fetch on_prepare
                on_configure on_install on_test on_fail]
            ) {
                my $orig = *{"${pkg}::${fn}"}{CODE} // next;
                *{"${pkg}::${fn}"} = sub { $DSL_RAN = true; goto &$orig };
            }
            my $def = Xeno::Recipe->new_default_def( _default_name($abs_file) );
            $Xeno::Recipe::CURRENT_DEF = $def;
            $STANDALONE                = { def => $def, path => $abs_file };
        }
        return;
    }
    sub load_file     ( $class, $path ) { return Xeno::Recipe->load_file($path) }
    sub find_xenofile ( $class, @args ) { return Xeno::Recipe->find_xenofile(@args) }

    END {
        return if $^C || !$DSL_RAN || !$STANDALONE || $?;
        my $state = $STANDALONE;
        $STANDALONE                = undef;
        $Xeno::Recipe::CURRENT_DEF = undef;
        my ( $help, $no_install, $skip_unsupported, $subcmd, $global, $cmd ) = _parse_standalone_argv(@ARGV);
        if ($help) {
            print <<~"END";
                Usage: perl $0 [options]

                Standalone runner for a xenofile. Defaults to installing the declared package.

                  --info              Inspect package metadata instead of installing
                  --test              Force rebuild and run on_test strictly
                  --no-install        Evaluate the xenofile and exit without running CLI
                  --skip-unsupported  Exit 0 with SKIP if package does not support this host/target
                  --dry-run           Print the resolution plan without building
                  --force             Force reinstall/rebuild even if cached
                  --menu              Open interactive feature menu when TTY is attached
                  -k static|shared    Override target linkage
                  -t <triple>         Override target triple
                  --abi <abi>         Override full target ABI key
                  --no-system         Skip host system probing
                END
            $? = 0;
            return;
        }
        return if $no_install;
        my $def = $state->{def};
        return unless defined $def->{name} && $def->{name} =~ /\S/;
        my $path     = $state->{path};
        my $hash     = -f $path ? sha256_hex( Xeno::Util::read_bytes($path) ) : '';
        my $xenofile = Xeno::Recipe->from_def( $def, $path, $hash );
        require Xeno::CLI;
        local $Xeno::Recipe::_PRELOADED{ $xenofile->name } = $xenofile;

        if ($skip_unsupported) {
            open my $err_fh, '>', \my $err_buf;
            my $rc = Xeno::CLI->new( stderr => $err_fh )->run( @$global, $subcmd, @$cmd, $xenofile->name );
            close $err_fh;
            if ( $rc != 0 &&
                $err_buf
                =~ /Cannot build '[^']+' on host '[^']+' \(unsupported\):|No matching version found in xenofile '[^']+'|Version '[^']+' \(alias '[^']+'\) in xenofile '[^']+' has no matching urls/
            ) {
                print "SKIP: " . $xenofile->name . " (unsupported on this platform)\n";
                $? = 0;
                return;
            }
            print STDERR $err_buf if length $err_buf;
            $? = $rc              if $rc;
            return;
        }
        my $rc = Xeno::CLI->new->run( @$global, $subcmd, @$cmd, $xenofile->name );
        $? = $rc if $rc;
    }
};
#
1;
