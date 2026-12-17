package main;

use strict;
use warnings;

use Carp         qw(croak);
use English      qw( -no_match_vars );
use File::Find   qw(find);
use File::Spec   ();
use File::Temp   qw(tempdir);
use FindBin      qw($Bin);
use Pod::Checker ();

require Test2::V0;
Test2::V0->import;

my $lib          = File::Spec->catdir( $Bin, File::Spec->updir, 'lib' );
my $main         = File::Spec->catfile( $lib, qw(Math RiceMath Thinfilm.pm) );
my $version_file = File::Spec->catfile( $Bin, File::Spec->updir, 'Changes' );

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "cannot read $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "cannot close $path: $OS_ERROR";
    return $text;
}

sub modules {
    my @found;
    find(
        {   no_chdir => 1,
            wanted   => sub { push @found, $File::Find::name if m{\.pm\z}xms && -f },
        },
        $lib
    );
    my @sorted = sort @found;
    return @sorted;
}

# Given every .pm file under lib/, when Pod::Checker runs, then it finds 0 errors and 0 warnings.
subtest(
    'Pod::Checker' => sub {
        my @files = modules();
        ok( scalar @files, 'at least one module' );
        for my $file (@files) {
            my $checker = Pod::Checker->new( -warnings => 2 );
            open my $null, '>', File::Spec->devnull or croak "cannot open null: $OS_ERROR";
            $checker->parse_from_file( $file, $null );
            close $null or croak "cannot close null: $OS_ERROR";
            is( $checker->num_errors,   0, "no POD errors in $file" );
            is( $checker->num_warnings, 0, "no POD warnings in $file" );
        }
    }
);

my $text = slurp($main);

# Given the main module, when its POD is read, then the 13 sections exist in order.
subtest(
    'sections' => sub {
        my @required = (
            'NAME',                      'VERSION',
            'SYNOPSIS',                  'DESCRIPTION',
            'INSTALLATION',              'EXPORTS',
            'FUNCTIONS',                 'ERRORS',
            'NUMBER TYPES AND ACCURACY', 'SEE ALSO',
            'SUPPORT',                   'AUTHOR',
            'COPYRIGHT AND LICENSE',
        );
        my @found = $text =~ m{^=head1 \s+ ([^\n]+?) \s* $}xmsg;
        is( \@found, \@required, 'the =head1 sections and their order' );
        like( $text, qr{https://justanyone\.com}xms, 'the author site is named' );
    }
);

# Given the exported names, when the POD is read, then each has a =head2 with text.
subtest(
    'coverage' => sub {
        require lib;
        lib->import($lib);
        require Math::RiceMath::Thinfilm;
        my @exported = @Math::RiceMath::Thinfilm::EXPORT_OK;
        ok( scalar @exported, 'names are exported' );
        for my $name (@exported) {
            my ($body) = $text =~ m{^=head2 \s+ \Q$name\E \s* \n (.*?) (?=^=head[12] | ^=cut)}xmsg;
            ok( defined $body && $body =~ m{\S}xms, "documentation of $name" );
            next if $name =~ m{_f32\z}xms;
            for my $topic (qw(Inputs Errors Example)) {
                like( $body // q{}, qr{\b \Q$topic\E :}xms, "$topic for $name" );
            }
        }
    }
);

# Given the SYNOPSIS code, when it runs, then it exits 0 and prints text.
subtest(
    'synopsis' => sub {
        my ($section) = $text =~ m{^=head1 \s SYNOPSIS \s*\n (.*?) ^=head1}xmsg;
        my @code      = $section =~ m{^[ ]{4}([^\n]*)\n}xmsg;
        my $code      = join "\n", @code;
        ok( length $code, 'the SYNOPSIS has a code block' );
        unlike( $code, qr{\$VERSION}xms, 'the code does not print the version' );
        like( $code, qr{\b print f? \b}xms, 'the code prints a result' );
        my $found = eval {
            require Math::RiceMath::Thinfilm;
            Math::RiceMath::Thinfilm::library_path();
        };
        if ( !$found ) {
            my $error = $EVAL_ERROR;
            if (   !$ENV{RICEMATH_THINFILM_LIB}
                && ref $error
                && $error->isa('Math::RiceMath::Thinfilm::Error::LibraryNotFound') )
            {
            SKIP: { skip( 'no native library on this machine', 2 ); }
                return;
            }
            croak $error;
        }
        my $dir  = tempdir( CLEANUP => 1 );
        my $file = File::Spec->catfile( $dir, 'synopsis.pl' );
        open my $out, '>', $file or croak "cannot write $file: $OS_ERROR";
        print {$out} "$code\n" or croak "cannot write $file: $OS_ERROR";
        close $out             or croak "cannot close $file: $OS_ERROR";
        open my $pipe, '-|', $^X, "-I$lib", $file or croak "cannot run: $OS_ERROR";
        local $INPUT_RECORD_SEPARATOR = undef;
        my $printed = <$pipe>;
        my $closed  = close $pipe;
        ok( $closed, 'the SYNOPSIS exits 0' );
        like( $printed // q{}, qr{\S}xms, 'the SYNOPSIS prints text' );
    }
);

# Given the dist, when Changes is read, then it mentions the current version.
subtest(
    'Changes' => sub {
        ok( -f $version_file, 'Changes exists' );
        my ($version) = $text =~ m{^our \s+ \$VERSION \s* = \s* 'v?([^']+)'}xms;
        ok( defined $version, 'the module has a version' );
        like( slurp($version_file), qr{\Q$version\E}xms, "Changes mentions $version" );
    }
);

done_testing();

1;
