package main;

use strict;
use warnings;

use Carp       qw(croak);
use English    qw( -no_match_vars );
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Config     qw(config_sh);

require Test2::V0;
Test2::V0->import;
skip_all('repository checkout required') if !-e "$Bin/../../.git";

my ($make) = config_sh() =~ m{^make='([^']+)'}xms;
$make ||= 'make';
my ($available) = grep { -x File::Spec->catfile( $_, $make ) } File::Spec->path;
skip_all("make is missing: $make") if !$available;

sub files {
    my ($root) = @_;
    my @names;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                return if !-f $File::Find::name;
                my $name = File::Spec->abs2rel( $File::Find::name, $root );
                push @names, $name;
            },
        },
        $root
    );
    return [ sort @names ];
}

# Capture command output through a pipe; all build writes happen in the temporary copy.
sub run_in {
    my ( $directory, @command ) = @_;
    my $pid = open my $pipe, '-|';
    croak "Cannot fork: $OS_ERROR" if !defined $pid;
    if ( !$pid ) {
        chdir $directory or croak "Cannot chdir: $OS_ERROR";
        open STDERR, '>&', \*STDOUT or croak "Cannot redirect stderr: $OS_ERROR";
        exec @command or croak "Cannot execute $command[0]: $OS_ERROR";
    }
    local $INPUT_RECORD_SEPARATOR = undef;
    my $output = <$pipe>;
    my $closed = close $pipe;
    ok( $closed, join q{ }, @command ) or diag($output);
    return $output;
}

# Given the dist, when packaged outside the checkout, then no build file enters the source tree.
my $root   = File::Spec->rel2abs("$Bin/..");
my $before = files($root);
my $temp   = tempdir( 'thinfilm-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
for my $name ( @{$before} ) {
    my ( $volume, $directories ) = File::Spec->splitpath($name);
    make_path( File::Spec->catdir( $temp, $directories ) );
    copy( "$root/$name", "$temp/$name" ) or croak "Cannot copy $name: $OS_ERROR";
}
for my $name (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( -f "$temp/$name", "The distribution includes $name" );
}
run_in( $temp, $EXECUTABLE_NAME, 'Makefile.PL' );
my $check = run_in( $temp, $make, 'distcheck' );
unlike(
    $check,
    qr{(?:Not\ in\ MANIFEST|No\ such\ file|not\ found)}xms,
    'distcheck finds no unlisted or missing files'
);

# Given generated metadata, when validated, then meta-spec 2 and release resources are exact.
run_in( $temp, $make, 'distmeta' );
require CPAN::Meta;
require CPAN::Meta::Validator;
my $meta      = CPAN::Meta->load_file("$temp/Math-RiceMath-Thinfilm-v0.1.2/META.json");
my $data      = $meta->as_struct;
my $validator = CPAN::Meta::Validator->new($data);
ok( $validator->is_valid, 'META.json validates against its meta-spec' );
is( $data->{'meta-spec'}{version}, 2,                                         'meta-spec 2' );
is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'],     'author' );
is( { map { $_ => 1 } @{ $data->{license} } }, { mit => 1, apache_2_0 => 1 }, 'dual licence' );
my $url = 'https://github.com/ricemath/ricemath-thinfilm';
is( $data->{resources},
    {   homepage   => "$url/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$url.git", web => $url },
        bugtracker => { web  => "$url/issues" },
    },
    'release resources'
);
run_in( $temp, $make, 'dist' );
my @archives = glob "$temp/Math-RiceMath-Thinfilm-*.tar.gz";
is( scalar @archives, 1, 'make dist produces one tarball' );
ok( @archives && -s $archives[0], 'The tarball is nonempty' );
like( $archives[0], qr{/Math-RiceMath-Thinfilm-v0[.]1[.]2[.]tar[.]gz\z}xms, 'strict tarball name' );
is( files($root), $before, 'Distribution checks leave the source tree unchanged' );

done_testing();

1;
