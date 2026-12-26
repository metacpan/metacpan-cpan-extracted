use v5.40;
use ExtUtils::Builder::Action::Command;
use ExtUtils::Builder::Util qw[split_like_shell];
use File::Spec::Functions   qw[catdir catfile];
#
load_extension('Dist::Build::Core');
#
my $cfg      = config();
my $cc       = $cfg->get('cc');
my $so_ext   = $cfg->get('so');
my $obj_ext  = $cfg->get('obj_ext') // ( $^O eq 'MSWin32' ? '.obj' : '.o' );
my $arch_lib = $cfg->get('archlibexp');
my $core_inc = catdir( $arch_lib, 'CORE' );
my $is_msvc  = ( $^O eq 'MSWin32' && $cc =~ /\bcl(?:\.exe)?\b/i );
#
my $src_file = 'lib/Parataxis.c';
my @headers  = sort glob 'src/*.h';
#
my $arch_dir = catdir(qw[blib arch auto Parataxis]);
my $temp_dir = catdir(qw[temp parataxis]);
my $lib_name = ( $^O eq 'MSWin32' ? '' : 'lib' ) . "parataxis.$so_ext";
#
my $obj_file  = catfile( $temp_dir, "Parataxis$obj_ext" );
my $built_lib = catfile( $temp_dir, $lib_name );
my $dest_lib  = catfile( $arch_dir, $lib_name );
#
my @ccflags       = split_like_shell( $cfg->get('ccflags')          // '' );
my @cccdlflags    = split_like_shell( $cfg->get('cccdlflags')       // '' );
my @extra_cflags  = split_like_shell( $ENV{PARATAXIS_EXTRA_CFLAGS}  // '' );
my @extra_ldflags = split_like_shell( $ENV{PARATAXIS_EXTRA_LDFLAGS} // '' );

# Ensure staging directories exist in the plan graph
&mkdir($temp_dir);
&mkdir($arch_dir);
#
my ( @compile_cmd, @link_cmd );
#
if ($is_msvc) {
    my $ld       = $cfg->get('ld') || 'link';
    my $libperl  = $cfg->get('libperl') // '';
    my $perl_lib = $libperl =~ s/^lib//r =~ s/\.(?:a|lib)$//r;
    my $implib   = catfile( $temp_dir, 'parataxis.lib' );
    @compile_cmd = ( $cc, '/nologo', '/c', '/std:c11', @ccflags, "/I$core_inc", '/Isrc', @extra_cflags, "/Fo$obj_file", $src_file );
    #
    @link_cmd = (
        $ld, '/nologo', '/DLL', "/OUT:$built_lib", "/IMPLIB:$implib", $obj_file,
        "/LIBPATH:$core_inc", "$perl_lib.lib", 'ws2_32.lib', @extra_ldflags
    );
}
else {
    my @platform_cflags = ( '-std=c11', '-fno-lto' );
    push @platform_cflags, '-fno-ret-protector' if $^O eq 'openbsd';
    @compile_cmd = ( $cc, '-c', @ccflags, @cccdlflags, @platform_cflags, "-I$core_inc", '-Isrc', @extra_cflags, '-o', $obj_file, $src_file );

    # Link via $cc (not raw $Config{ld}) so -Wl,... flags work everywhere.
    my ( @link_mode, @platform_ldflags );
    if ( $^O eq 'MSWin32' ) {
        my $libperl  = $cfg->get('libperl') // '';
        my $perl_lib = $libperl =~ s/^lib//r =~ s/\.(?:a|lib)$//r;
        @link_mode = ('-shared');
        push @platform_ldflags, "-L$core_inc", "-l$perl_lib", '-lws2_32';
    }
    elsif ( $^O eq 'darwin' ) {    # Separate argv elements (unlike a shell string); -dynamiclib matches .dylib ($Config{so})
        @link_mode = ( '-dynamiclib', '-undefined', 'dynamic_lookup' );
    }
    else {
        @link_mode = ('-shared');
        push @platform_ldflags, '-Wl,-z,nobtcfi' if $^O eq 'openbsd';
        my $useshrplib = $cfg->get('useshrplib');
        if ( $useshrplib && $useshrplib ne 'false' ) {
            push @platform_ldflags, "-L$core_inc", "-Wl,-rpath,$core_inc";
            push @platform_ldflags, split_like_shell( $cfg->get('ldflags') // '' ) if $^O eq 'android';
            push @platform_ldflags, '-lperl' if grep { -e catfile( $core_inc, $_ ) } qw[libperl.so libperl.a libperl.dylib libperl.dll.a];
        }

        # Preserve pthread / rt libs on older glibc, BSDs, and Solaris if Perl links them
        my @sys_libs = grep {/\A-l(?:pthread|thr|rt)\b/} split_like_shell( $cfg->get('perllibs') // $cfg->get('libs') // '' );
        my %seen;
        push @platform_ldflags, grep { !$seen{$_}++ } @sys_libs;
    }
    @link_cmd = ( $cc, @link_mode, '-o', $built_lib, $obj_file, @platform_ldflags, @extra_ldflags );
}
#
create_node(
    target       => $obj_file,
    type         => 'file',
    dependencies => [ $temp_dir, $src_file, @headers ],
    actions      => [ ExtUtils::Builder::Action::Command->new( command => \@compile_cmd ) ]
);
#
create_node(
    target       => $built_lib,
    type         => 'file',
    dependencies => [ $temp_dir, $obj_file ],
    actions      => [ ExtUtils::Builder::Action::Command->new( command => \@link_cmd ) ]
);

# Copy only the shared library into blib/arch/auto/Parataxis/ (never copy_executable, which rewrites shebangs; and
# never link MSVC .exp/.lib directly into blib/).
create_node(
    target       => $dest_lib,
    type         => 'file',
    dependencies => [ $arch_dir, $built_lib ],
    actions      => [
        ExtUtils::Builder::Action::Command->new(
            command => [
                $^X, '-MFile::Copy=copy', '-e',
                'copy($ARGV[0], $ARGV[1]) or die "copy failed: $!\n"; chmod 0755, $ARGV[1] or die "chmod failed: $!\n";',
                $built_lib, $dest_lib
            ]
        )
    ]
);
create_phony( 'code', $dest_lib );
