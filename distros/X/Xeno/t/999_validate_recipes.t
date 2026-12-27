use v5.40;

BEGIN {
    if ( -d 'blib/lib' ) {
        require blib;
        blib->import;
    }
    elsif ( -d 'lib' && -f 'lib/Xeno.pm' ) {
        require lib;
        lib->import('lib');
    }
}
use File::Basename qw[basename dirname];
use File::Spec     ();
use Test2::V1 -ipP;
use Xeno::ABI;
use Xeno::Recipe;
use Xeno::Recipe::Context;
use Xeno::Repo;
#
my $RECIPES_ROOT = $ENV{XENO_RECIPES} // './xenofiles';
plan skip_all => "No xenofiles directory found at '$RECIPES_ROOT'" unless -d $RECIPES_ROOT;
#
my @ABIS = (
    { label => 'linux-x64',   abi => Xeno::ABI->parse('linux-x64-gnu'),    host => Xeno::ABI->parse('linux-x64-gnu') },
    { label => 'linux-a64',   abi => Xeno::ABI->parse('linux-a64-gnu'),    host => Xeno::ABI->parse('linux-x64-gnu') },
    { label => 'macosx-a64',  abi => Xeno::ABI->parse('macosx-a64-apple'), host => Xeno::ABI->parse('macosx-a64-apple') },
    { label => 'windows-x64', abi => Xeno::ABI->parse('windows-x64-msvc'), host => Xeno::ABI->parse('windows-x64-msvc') },
    { label => 'mingw-x64',   abi => Xeno::ABI->parse('windows-x64-ucrt'), host => Xeno::ABI->parse('windows-x64-ucrt') }
);
#
my @xenofiles;
opendir my $dh_root, $RECIPES_ROOT or die "Cannot read '$RECIPES_ROOT': $!\n";
for my $shard ( sort grep { $_ ne '.' && $_ ne '..' && $_ !~ /\A\./ } readdir $dh_root ) {
    my $shard_path = File::Spec->catdir( $RECIPES_ROOT, $shard );
    if ( -f $shard_path && $shard =~ /\.pl\z/ ) {
        push @xenofiles, { name => ( $shard =~ s/\.pl\z//r ), path => $shard_path, shard => undef };
        next;
    }
    next unless -d $shard_path;
    opendir my $dh_shard, $shard_path or next;
    for my $entry ( sort grep { $_ ne '.' && $_ ne '..' } readdir $dh_shard ) {
        my $epath = File::Spec->catdir( $shard_path, $entry );
        if ( -f $epath && $entry =~ /\.pl\z/ ) {
            push @xenofiles, { name => ( $entry =~ s/\.pl\z//r ), path => $epath, shard => $shard };
        }
        elsif ( -d $epath ) {
            for my $fname ( 'xenofile.pl', "$entry.pl" ) {
                my $cand = File::Spec->catfile( $epath, $fname );
                if ( -f $cand ) {
                    push @xenofiles, { name => $entry, path => $cand, shard => $shard };
                    last;
                }
            }
        }
    }
    closedir $dh_shard;
}
closedir $dh_root;
#
ok scalar(@xenofiles) > 0, "Discovered " . scalar(@xenofiles) . " xenofile(s) under '$RECIPES_ROOT'";
#
subtest 'Xeno::Repo discovery matches all filesystem xenofiles' => sub {
    my $repo  = Xeno::Repo->new( local_dirs => [$RECIPES_ROOT], repos => [], offline => 1 );
    my @names = $repo->list_names;
    my %got   = map { $_ => 1 } @names;
    for my $rf (@xenofiles) {
        ok $got{ $rf->{name} }, "Repo::list_names includes '$rf->{name}'";
        is $repo->find_xenofile( $rf->{name} ), $rf->{path}, "Repo::find_xenofile resolves '$rf->{name}'";
    }
};
#
for my $rf (@xenofiles) {
    subtest "Recipe: $rf->{name}" => sub {
        if ( defined $rf->{shard} ) {
            is Xeno::Recipe->shard_for( $rf->{name} ), $rf->{shard}, "shard directory matches '$rf->{name}'";
        }
        my $xenofile = eval { Xeno::Recipe->load_file( $rf->{path} ) };
        is $@, '', "load_file('$rf->{path}') succeeded";
        isa_ok $xenofile, 'Xeno::Recipe';
        is $xenofile->name, $rf->{name}, 'xenofile name matches directory/filename';
        my $evaluated = 0;
        for my $case (@ABIS) {
            my $probe_ctx = Xeno::Recipe::Context->new(
                xenofile => $xenofile,
                abi      => $case->{abi},
                host_abi => $case->{host},
                options  => ( $xenofile->coerce_options( {}, $case->{abi}, $case->{host} ) )[0]
            );
            my @cands = $xenofile->matching_versions( undef, $probe_ctx );
            if ( @cands || !$xenofile->available_versions ) {
                my $ev = eval { $xenofile->evaluate( $case->{abi}, host_abi => $case->{host} ) };
                is $@, '', "evaluate on $case->{label} succeeded";
                ok ref($ev) eq 'HASH',                                "evaluate on $case->{label} returned hashref";
                ok defined( $ev->{version} ) && $ev->{version} ne '', "selected version on $case->{label}";
                ok ref( $ev->{sources} ) eq 'ARRAY',                  "sources is ARRAY on $case->{label}";
                for my $src ( $ev->{sources}->@* ) {
                    next unless ref($src) eq 'HASH' && defined $src->{url};
                    unlike $src->{url}, qr/\$\((?:version|ver)\)/, "no unexpanded \$(version) in URL on $case->{label}";
                }
                $evaluated++;
            }
            else {
                like dies { $xenofile->evaluate( $case->{abi}, host_abi => $case->{host} ) }, qr/No matching version/,
                    "gated ABI $case->{label} cleanly rejects evaluation";
            }
        }
        ok $evaluated >= 1, "evaluated cleanly on at least one target/host ABI";
    };
}
#
if ( my ($ndk_rf) = grep { $_->{name} eq 'ndk' } @xenofiles ) {
    subtest 'ndk xenofile semantics (host versionfiles, URL transform, pathenvs, macOS arm64 check)' => sub {
        my $ndk = Xeno::Recipe->load_file( $ndk_rf->{path} );
        for my $pair (
            [ 'linux-x64-gnu',    'linux',   'r29-linux',   '4abbbcdc842f3d4879206e9695d52709603e52dd68d3c1fff04b3b5e7a308ecf' ],
            [ 'macosx-a64-apple', 'darwin',  'r29-darwin',  'ce5e4b100ec5fe5be4eb3edcb2c02528824ff9cda3860f5304619be6c3da34d3' ],
            [ 'windows-x64-msvc', 'windows', 'r29-windows', '4f83a1a87ea0d33ae2b43812ce27b768be949bc78acf90b955134d19e3068f1c' ]
        ) {
            my ( $abi_s, $tag_host, $tag, $sha ) = @$pair;
            my $abi = Xeno::ABI->parse($abi_s);
            my $ev  = $ndk->evaluate( Xeno::ABI->parse('android-a64-bionic'), host_abi => $abi );
            is $ev->{version},            '29.0',                                                          "$abi_s selects 29.0";
            is $ev->{sources}[0]{url},    "https://dl.google.com/android/repository/android-ndk-$tag.zip", "$abi_s URL expanded";
            is $ev->{sources}[0]{sha256}, $sha,                                                            "$abi_s SHA-256 matches";
            ok $ev->{pathenvs}{ANDROID_NDK_ROOT} && $ev->{pathenvs}{ANDROID_NDK_HOME}, "$abi_s marks NDK env vars as pathenvs";
        }
        my $mac_arm = Xeno::ABI->parse('macosx-a64-apple');
        my $ev253   = $ndk->evaluate( Xeno::ABI->parse('android-a64-bionic'), host_abi => $mac_arm, version => '25.3' );
        is $ev253->{sources}[0]{url}, 'https://dl.google.com/android/repository/android-ndk-r25d-darwin.zip', 'macOS-only 25.3 transforms to r25d';
        my $ev22 = $ndk->evaluate( Xeno::ABI->parse('android-a64-bionic'), host_abi => Xeno::ABI->parse('linux-x64-gnu'), version => '22.0' );
        is $ev22->{sources}[0]{url}, 'https://dl.google.com/android/repository/android-ndk-r22-linux-x86_64.zip', 'NDK < 23 appends -x86_64';
        my $ev23 = $ndk->evaluate( Xeno::ABI->parse('android-a64-bionic'), host_abi => $mac_arm, version => '23.0' );
        like dies { $ndk->check_hook->( $ev23->{context} ) }, qr/unsupported architecture/, 'on_check rejects <= 23.0 on macosx arm64';
    };
}
#
if ( my ($filc_rf) = grep { $_->{name} eq 'filc' } @xenofiles ) {
    subtest 'filc xenofile semantics (linux-x64 gating + patchelf tool dep)' => sub {
        my $filc = Xeno::Recipe->load_file( $filc_rf->{path} );
        my $lin  = Xeno::ABI->parse('linux-x64-gnu');
        my $ev   = $filc->evaluate( $lin, host_abi => $lin );
        is $ev->{version},         '0.678', 'filc selects 0.678 on linux-x64';
        is $ev->{sources}[0]{url}, 'https://github.com/pizlonator/fil-c/releases/download/v0.678/filc-0.678-linux-x86_64.tar.xz', 'filc URL expanded';
        is [ map {"$_"} $ev->{requires_tool}->@* ], ['patchelf'], 'patchelf declared as host tool dep on linux-x64';
        my $win = Xeno::ABI->parse('windows-x64-msvc');
        like dies { $filc->evaluate( $win, host_abi => $win ) }, qr/No matching version/, 'filc gated out on non-linux-x64';
    };
}
#
done_testing;
