use v5.40;
use File::Spec ();
use Xeno::Recipe;
#
name 'cmake';
github 'Kitware/CMake';
kind 'binary';
description 'Cross-platform family of tools designed to build, test and package software';
homepage 'https://cmake.org';
license 'BSD-3-Clause';
driver 'archive';
#
add_version '4.5.1' => [
    sub ($ctx) {
        my $ver  = $ctx->version;
        my $os   = $ctx->os;
        my $arch = $ctx->arch;
        if ( $os eq 'windows' ) {
            return {
                release          => "cmake-$ver-windows-x86_64.zip",
                tag              => "v$ver",
                sha256           => 'bfe6eadb245dc8213e0d3feea316b520cb2aae92f5667ffd76059ba6b05c430c',
                strip_components => 1
                }
                if $arch eq 'x64';
            return {
                release          => "cmake-$ver-windows-arm64.zip",
                tag              => "v$ver",
                sha256           => '6782f11382941bb85c406eb3bd32a702222d8956535ae9cec5ee77395be2cc78',
                strip_components => 1
                }
                if $arch eq 'a64';
            return {
                release          => "cmake-$ver-windows-i386.zip",
                tag              => "v$ver",
                sha256           => 'e0fd91fc73510633e1779315793fabae88619a0384bb8eefa953447ff5eb08dc',
                strip_components => 1
                }
                if $arch eq 'a32';
        }
        elsif ( $os eq 'linux' ) {
            return {
                release          => "cmake-$ver-linux-x86_64.tar.gz",
                tag              => "v$ver",
                sha256           => '83b71181fb62b4fe8f26067a9321448572e7a43bd04ff6c7f54a24c33698f16d',
                strip_components => 1
                }
                if $arch eq 'x64';
            return {
                release          => "cmake-$ver-linux-aarch64.tar.gz",
                tag              => "v$ver",
                sha256           => '3bec208f11ed96c173032eeaf97937c54dd246acefee22acd7794a6b4e70d536',
                strip_components => 1
                }
                if $arch eq 'a64';
        }
        elsif ( $ctx->is_plat('darwin') ) {
            return {
                release          => "cmake-$ver-macos-universal.tar.gz",
                tag              => "v$ver",
                sha256           => 'e1fb288543e4eb2a410e385ecebc64323bda51f0205782f2b094ccd5d572ca2d',
                strip_components => 1,
                subdir           => 'CMake.app/Contents'
            };
        }
        elsif ( $os eq 'solaris' ) {
            return {
                release          => "cmake-$ver-sunos-x86_64.tar.gz",
                tag              => "v$ver",
                sha256           => 'd76ab9fa4c0a22c81dcec1cfd35b49d407c3c50cbd4f48d27aeddb6ecf8a9ed8',
                strip_components => 1
                }
                if $arch eq 'x64' || $arch =~ /i86pc.*64/i;
        }
        return undef;
    },

    # Source fallback for platforms without an upstream binary tarball
    {   release          => 'cmake-4.5.1.tar.gz',
        tag              => 'v4.5.1',
        sha256           => 'a79bf33cbe05686fdf79c2bbbcfe5e8e62ad16d3d540fa737cbedfeed41fb69e',
        strip_components => 1,
        driver           => 'custom'
    }
];
#
add_tool_deps 'make', when => sub ($ctx) {
    ( $ctx->source->{driver} // 'archive' ) eq 'custom';
};
#
on_install sub ($ctx) {
    if ( ( $ctx->driver // 'archive' ) eq 'custom' ) {
        my $make = $ctx->find_tool('make') // $ctx->find_tool('gmake') // 'make';
        $ctx->run_in( $ctx->src_dir, 'sh',  'bootstrap', '--prefix=' . $ctx->stage_dir, '--parallel=' . $ctx->jobs );
        $ctx->run_in( $ctx->src_dir, $make, '-j' . $ctx->jobs );
        $ctx->run_in( $ctx->src_dir, $make, 'install' );
        return;
    }
    $ctx->run_driver('archive');
};
#
on_test sub ($ctx) {
    my $exe = File::Spec->catfile( $ctx->stage_dir, 'bin', ( $ctx->is_windows ? 'cmake.exe' : 'cmake' ) );
    die "Expected cmake binary at '$exe'\n" unless -f $exe;
    $ctx->run( $exe, '--version' )          unless $ctx->is_cross;
};
