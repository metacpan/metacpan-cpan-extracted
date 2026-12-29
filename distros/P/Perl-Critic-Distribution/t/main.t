#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

=head1 NAME

t/main.t - one parse per file for every collector, and a cache that holds
what each collector returned

=cut

use Test::More;
use Test::Fatal qw{exception};
use File::Path  qw{make_path};
use File::Temp  qw{tempdir};
use File::Slurper::Temp();
use Config();
use Cpanel::JSON::XS();
use IO::Pipe();
use POSIX();
use IO::Compress::Gzip();
use IO::Uncompress::Gunzip();
use Scalar::Util();
use PPI();

use Perl::Critic::Document();

use Perl::Critic::Distribution;

my $D = 'Perl::Critic::Distribution';

# A distribution of its own, with a file in each place that is read and one in
# a place that is not.
sub dist {
    my $root = tempdir( CLEANUP => 1 );
    make_path( map { "$root/$_" } qw{bin lib/Some t xt templates} );
    write_file( "$root/dist.ini",          "name = Some\n" );
    write_file( "$root/bin/run",           "#!/usr/bin/perl\nSome::go();\n" );
    write_file( "$root/lib/Some.pm",       "package Some;\nsub go { 1 }\n1;\n" );
    write_file( "$root/lib/Some/Thing.pm", "package Some::Thing;\nsub it { 1 }\n1;\n" );
    write_file( "$root/t/a.t",             "use Some;\nSome::go();\n" );
    write_file( "$root/xt/b.t",            "use Some;\n" );
    write_file( "$root/templates/x.pl",    "1;\n" );
    return Cwd::abs_path($root);
}

sub write_file {
    my ( $path, $text ) = @_;
    File::Slurper::Temp::write_text( $path, $text );
    return;
}

# A collector that counts its calls, and notes the document it was handed.
sub counter {
    my ( $name, %opts ) = @_;
    my %seen = ( calls => 0, docs => {} );
    $D->register(
        name                => $name,
        version             => $opts{version} // 1,
        stash_checks_stamps => $opts{stash_checks_stamps},
        collect             => sub {
            my ( $ppi, $file, $area ) = @_;
            $seen{calls}++;
            $seen{docs}{$file} = Scalar::Util::refaddr($ppi);
            my @subs;
            foreach my $sub ( @{ $ppi->find('PPI::Statement::Sub') || [] } ) {
                push @subs, $sub->name;
            }
            return { area => $area, subs => \@subs };
        },
    );
    return \%seen;
}

subtest 'register' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    like(
        exception {
            $D->register( collect => sub { } )
        },
        qr/needs[ ]a[ ]name/xs,
        'a collector needs a name'
    );
    like( exception { $D->register( name => 'x', collect => 'no' ) }, qr/code[ ]reference/xs, 'and collect, as code' );
    is( $D->register( name => 'x', collect => sub { } ), 'x', 'and returns its name' );
};

subtest 'root_of and for_file' => sub {
    local %Perl::Critic::Distribution::FOR;
    my $root = dist();

    is_deeply( [ $D->root_of("$root/lib/Some/Thing.pm") ], [ $root, 'lib' ], 'a module is in lib' );
    is_deeply( [ $D->root_of("$root/bin/run") ],           [ $root, 'bin' ], 'a program in bin' );
    is_deeply( [ $D->root_of("$root/t/a.t") ],             [ $root, 't' ],   'a test in t' );
    is_deeply( [ $D->root_of("$root/templates/x.pl") ],    [],               'and a file in no part that is read is in none' );
    is_deeply( [ $D->root_of(undef) ],                     [],               'nor is source with no file name' );

    make_path("$root/t/lib");
    write_file( "$root/t/lib/Helper.pm", "package Helper;\n1;\n" );
    is_deeply( [ $D->root_of("$root/t/lib/Helper.pm") ], [ $root, 't' ], 'a module under t/lib is in t, because the nearest root decides' );

    make_path( "$root/blib/lib/Some", "$root/blib/script", "$root/blib/arch/auto" );
    write_file( "$root/blib/lib/Some/Thing.pm", "package Some::Thing;\nsub it { 1 }\n1;\n" );
    write_file( "$root/blib/script/run",        "#!/usr/bin/perl\nSome::go();\n" );
    write_file( "$root/blib/arch/auto/x.pl",    "1;\n" );
    is_deeply( [ $D->root_of("$root/blib/lib/Some/Thing.pm") ], [ $root, 'lib' ], 'a module that the build copied to blib/lib is in lib' );
    is_deeply( [ $D->root_of("$root/blib/script/run") ],        [ $root, 'bin' ], 'a program that the build copied to blib/script is in bin' );
    is_deeply( [ $D->root_of("$root/blib/arch/auto/x.pl") ],    [], 'and nothing else in blib is in a part' );

    my $loose = Cwd::abs_path( tempdir( CLEANUP => 1 ) );
    make_path("$loose/lib");
    write_file( "$loose/lib/Loose.pm", "package Loose;\n1;\n" );
    is_deeply( [ $D->root_of("$loose/lib/Loose.pm") ], [ $loose, 'lib' ], 'with no root marker, the directory that holds lib' );
    {
        local @Perl::Critic::Distribution::INSTALL_DIRS = ("$loose/lib");
        is_deeply( [ $D->root_of("$loose/lib/Loose.pm") ], [], 'but none under a directory that perl installs to, where it would be the whole library' );
    }
    {
        local @Perl::Critic::Distribution::INSTALL_DIRS = ();
        local $ENV{PERL5LIB} = join $Config::Config{path_sep}, '/bogus', q{}, "$loose/lib";
        is_deeply( [ $D->root_of("$loose/lib/Loose.pm") ], [], 'nor under a directory of PERL5LIB, where local::lib installs' );
        local $ENV{PERL5LIB} = "$loose/li";
        is_deeply( [ $D->root_of("$loose/lib/Loose.pm") ], [ $loose, 'lib' ], 'and a directory decides only for what is under it, not for each path that starts with its name' );

        local $ENV{PERL5LIB} = "$loose/lib";
        write_file( "$loose/.git", "gitdir: /bogus\n" );
        is_deeply( [ $D->root_of("$loose/lib/Loose.pm") ], [ $loose, 'lib' ], 'a root marker keeps its root, so a checkout in PERL5LIB is still a distribution' );
    }

    my $dist = $D->for_file( "$root/lib/Some.pm", cache_dir => undef );
    is( $dist->root,                                         $root, 'for_file finds the root' );
    is( $D->for_file( "$root/bin/run", cache_dir => undef ), $dist, 'and returns the same object for another file of it' );
    isnt( $D->for_file( "$root/bin/run", cache_dir => tempdir( CLEANUP => 1 ) ), $dist, 'but not for another cache' );
    is( $D->for_file( "$root/templates/x.pl", cache_dir => undef ), undef, 'and nothing for a file in no part that is read' );
};

subtest 'every collector, one parse per file' => sub {
    local %Perl::Critic::Distribution::FOR;
    local %Perl::Critic::Distribution::COLLECTORS;
    my $root = dist();
    my $one  = counter('one');
    my $two  = counter('two');

    my $dist = $D->for_file( "$root/lib/Some.pm", cache_dir => undef );
    my $got  = $dist->collected('one');

    is_deeply( [ sort keys %$got ],         [ map { "$root/$_" } qw{bin/run lib/Some.pm lib/Some/Thing.pm t/a.t xt/b.t} ], 'each Perl file of bin, lib, t and xt' );
    is_deeply( $got->{"$root/lib/Some.pm"}, { area => 'lib', subs => ['go'] },                                             'with what the collector returned, given its area' );
    is( $one->{calls}, 5, 'the collector ran once per file' );
    is( $two->{calls}, 5, 'and so did the other one, in the same walk' );
    is_deeply( $two->{docs}, $one->{docs}, 'handed the same document, so each file was parsed once' );

    $dist->collected('two');
    $dist->collected('one');
    is( $one->{calls} + $two->{calls}, 10,    'and asking again parses nothing' );
    is( $dist->area_of("$root/t/a.t"), 't',   'area_of says where a file is' );
    is( $dist->area_of('/bogus'),      undef, 'and nothing for a file it did not read' );

    like( exception { $dist->collected('nobody') }, qr/No[ ]collector/xs, 'a name nobody registered dies' );

    my $late = counter('late');
    is_deeply( $dist->collected('late')->{"$root/bin/run"}{subs}, [], 'a collector registered after the walk is filled in' );
    is( $late->{calls},                5,  'on every file' );
    is( $one->{calls} + $two->{calls}, 10, 'without running the others again' );
};

subtest 'a refresh in the right-hand side of an assignment' => sub {
    local %Perl::Critic::Distribution::FOR;
    local %Perl::Critic::Distribution::COLLECTORS;
    my $root = dist();
    counter('one');

    # A policy keeps what it builds from collected data this way, and a plain
    # eval, because inside the block of exception the fault does not show.
    my $dist = $D->for_file( "$root/lib/Some.pm", cache_dir => undef );
    my %index_for;
    my $died = eval {
        $index_for{$root} //= do { $dist->collected('one'); { built => 1 } };
        1;
    } ? undef : $@;
    is( $died, undef, 'leaves the target of the assignment writable' );
    is_deeply( $index_for{$root}, { built => 1 }, 'which then holds what the right-hand side gave' );
};

subtest 'the cache on disk' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    my $root  = dist();
    my $cache = tempdir( CLEANUP => 1 );
    my $one   = counter('one');
    counter('two');

    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('one');
    }
    my ($written) = glob("$cache/*.json.gz");
    ok( $written, 'the first process writes the cache' );

    # A new process is an empty %FOR.
    my $first = $one->{calls};
    {
        local %Perl::Critic::Distribution::FOR;
        my $got = $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('one');
        is( $one->{calls}, $first, 'the next process parses nothing' );
        is_deeply( $got->{"$root/lib/Some/Thing.pm"}{subs}, ['it'], 'and has what was collected' );
    }

    write_file( "$root/lib/Some/Thing.pm", "package Some::Thing;\nsub it { 1 }\nsub more { 2 }\n1;\n" );
    {
        local %Perl::Critic::Distribution::FOR;
        my $got = $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('one');
        is( $one->{calls}, $first + 1, 'a file that changed is parsed again, alone' );
        is_deeply( $got->{"$root/lib/Some/Thing.pm"}{subs}, [qw{it more}], 'and its new data is there' );
    }

    my $before_one = $one->{calls};
    counter( 'two', version => 2 );
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('two');
        is( $one->{calls}, $before_one, 'a new version of one collector does not run the others' );
    }

    unlink "$root/xt/b.t";
    {
        local %Perl::Critic::Distribution::FOR;
        my $got = $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('one');
        ok( !exists $got->{"$root/xt/b.t"}, 'a file that is gone drops out' );
    }

    my $none = tempdir( CLEANUP => 1 );
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$root/lib/Some.pm", cache_dir => undef )->collected('one');
    }
    is_deeply( [ glob("$none/*") ], [], 'with no cache_dir, nothing is written' );
};

subtest 'the data of a collector that is not registered is kept' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    my $root  = dist();
    my $cache = tempdir( CLEANUP => 1 );
    my $one   = counter('one');
    counter('two');
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('one');
    }

    # The next process has only two, and then one comes back.
    delete $Perl::Critic::Distribution::COLLECTORS{one};
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('two');
    }
    my $calls = $one->{calls};
    counter('one');
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('one');
    }
    is( $one->{calls}, $calls, 'so a process that registers it again parses nothing' );
};

# The key that this version of the module writes, read back from a cache it
# wrote, so that a case can be a current cache with one thing wrong in it.
sub key_in {
    my ($gz) = @_;
    IO::Uncompress::Gunzip::gunzip( $gz => \my $json ) or die "$gz: $IO::Uncompress::Gunzip::GunzipError";
    return Cpanel::JSON::XS->new->decode($json)->{key};
}

subtest 'a cache that cannot be used is ignored' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    my $root  = dist();
    my $cache = tempdir( CLEANUP => 1 );
    my $one   = counter('one');
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('one');
    }
    my ($file) = glob("$cache/*.json.gz");

    # The magic number of gzip, and then no gzip.
    my $not_gzip = chr(0x1f) . chr(0x8b) . ' not gzip';

    # A current cache in which one file has a stamp and nothing else.
    my $entry = '{"key":"' . key_in($file) . '","files":{"' . "$root/lib/Some.pm" . '":{"stamp":"' . $D->stamp("$root/lib/Some.pm") . '"}}}';
    foreach my $case (
        [ 'that is not gzip',        $not_gzip,                      0, 5 ],
        [ 'that is not JSON',        '{ not json',                   1, 5 ],
        [ 'from another version',    '{"key":"0/bogus","files":{}}', 1, 5 ],
        [ 'with an entry cut short', $entry,                         1, 5 ],
    ) {
        my ( $label, $bytes, $compress, $parses ) = @$case;
        if ($compress) {
            IO::Compress::Gzip::gzip( \$bytes => \my $gz );
            $bytes = $gz;
        }
        File::Slurper::Temp::write_binary( $file, $bytes );

        my $calls = $one->{calls};
        local %Perl::Critic::Distribution::FOR;
        my $got = $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->collected('one');
        is( $one->{calls} - $calls, $parses, "a cache $label is not trusted" );
        is_deeply( $got->{"$root/lib/Some.pm"}{subs}, ['go'], 'and the data is right' );
    }
};

subtest 'stash and keep' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    my $root  = dist();
    my $cache = tempdir( CLEANUP => 1 );
    counter('one');
    {
        local %Perl::Critic::Distribution::FOR;
        my $dist = $D->for_file( "$root/lib/Some.pm", cache_dir => $cache );
        is( $dist->stash('one'), undef, 'nothing is kept at first' );
        ok( $dist->keep( one => { worked => 'out' } ), 'keep writes the cache' );
        is_deeply( $dist->stash('one'), { worked => 'out' }, 'and the stash has it' );
        like( $dist->stamp_of("$root/lib/Some.pm"), qr/\A\d+:\d+:\d+:/xs, 'stamp_of gives the stamp the file was read with' );
    }
    {
        local %Perl::Critic::Distribution::FOR;
        is_deeply( $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->stash('one'), { worked => 'out' }, 'the next process reads it' );
    }
    counter( 'one', version => 2 );
    {
        local %Perl::Critic::Distribution::FOR;
        is( $D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->stash('one'), undef, 'and another version of the collector does not' );
    }
};

# The stamp of the one cache in a directory, to tell whether it was written.
# A write replaces the file, so its inode changes even when its bytes do not.
sub cache_stamp {
    my ($dir)  = @_;
    my ($file) = glob("$dir/*.json.gz");
    return $file ? $D->stamp($file) : undef;
}

subtest 'use_document' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    local %Perl::Critic::Distribution::DOCUMENT;
    my $root  = dist();
    my $cache = tempdir( CLEANUP => 1 );
    my $file  = "$root/lib/Some.pm";
    my $one   = counter('one');
    counter('two');
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( $file, cache_dir => $cache )->collected('one');
    }
    my $written = cache_stamp($cache);

    like( exception { $D->use_document( undef, 'sub x { 1 }' ) },   qr/needs[ ]the[ ]name/xs,              'a document needs the name of its file' );
    like( exception { $D->use_document( $file, ['sub x { 1 }'] ) }, qr/PPI::Document[ ]or[ ]a[ ]string/xs, 'and content that is a document or a string' );
    is( $D->use_document( "$root/lib/../lib/Some.pm", undef ),         $file, 'and returns the absolute path that collected keys it by' );
    is( $D->use_document( '/bogus/dir/Some.pm',       'sub x { 1 }' ), undef, 'or nothing for a file whose directory is not there' );
    is_deeply( \%Perl::Critic::Distribution::DOCUMENT, {}, 'and keeps nothing for it' );

    my $buffer = PPI::Document->new( \"package Some;\nsub go { 1 }\nsub typed { 2 }\n1;\n" );
    is( $D->document_of($file), undef, 'document_of gives nothing for a file with no document' );
    is( $D->document_of(undef), undef, 'nor for no file' );
    $D->use_document( $file, $buffer );
    is( $D->document_of("$root/lib/../lib/Some.pm"), $buffer, 'document_of gives the document that use_document holds, by any path of the file' );
    $D->use_document( "$root/lib/Other.pm", 'sub other { 1 }' );
    is( $D->document_of("$root/lib/Other.pm"), undef, 'and nothing for a document given as source that no collector parsed' );
    ok( $D->has_document("$root/lib/../lib/Other.pm"), 'has_document is true for a document given as source, by any path of the file' );
    ok( $D->has_document($file),                       'and for one given as a PPI::Document' );
    ok( !$D->has_document("$root/lib/Some/Thing.pm"),  'and false for a file with no document' );
    ok( !$D->has_document(undef),                      'and for no file' );
    $D->use_document( "$root/lib/Other.pm", undef );
    ok( !$D->has_document("$root/lib/Other.pm"), 'and for a file whose document is forgotten' );
    {
        local %Perl::Critic::Distribution::FOR;
        my $calls = $one->{calls};
        my $dist  = $D->for_file( $file, cache_dir => $cache );
        my $got   = $dist->collected('one');
        is_deeply( $got->{$file}{subs}, [qw{go typed}], 'the collectors read the document, not the file on disk' );
        is( $one->{calls} - $calls, 1,                              'and nothing else, since every other file comes from the cache' );
        is( $one->{docs}{$file},    Scalar::Util::refaddr($buffer), 'handed the document itself, so the file is not parsed again' );
        is( cache_stamp($cache),    $written,                       'and the cache is not written for it' );
        like( $dist->stamp_of($file), qr/\Adocument:/xs, 'its stamp is the stamp of the document, which no file has' );

        ok( !$dist->keep( one => { from => 'buffer' } ), 'keep does not write the cache while a document is in use' );
        is_deeply( $dist->stash('one'), { from => 'buffer' }, 'but this process has the stash' );
        is( cache_stamp($cache), $written, 'and the cache is the same' );

        $D->use_document( $file, "package Some;\nsub retyped { 3 }\n1;\n" );
        is_deeply( $dist->collected('one')->{$file}{subs}, ['retyped'], 'a new document, as a string, is seen in the same process' );

        write_file( "$root/lib/Some/Thing.pm", "package Some::Thing;\nsub it { 1 }\nsub new_on_disk { 2 }\n1;\n" );
        $D->use_document( "$root/lib/Some/Fresh.pm", "package Some::Fresh;\nsub fresh { 1 }\n1;\n" );
        $got = $dist->collected('one');
        is_deeply( $got->{"$root/lib/Some/Thing.pm"}{subs}, [qw{it new_on_disk}],                 'and a call of use_document sees a file that changed on disk' );
        is_deeply( $got->{"$root/lib/Some/Fresh.pm"},       { area => 'lib', subs => ['fresh'] }, 'and a document for a file that is not on disk yet is in the distribution' );
        isnt( cache_stamp($cache), $written, 'the file that changed on disk is written to the cache' );

        my ($gz) = glob("$cache/*.json.gz");
        IO::Uncompress::Gunzip::gunzip( $gz => \my $json ) or die "$gz: $IO::Uncompress::Gunzip::GunzipError";
        my $files = Cpanel::JSON::XS->new->decode($json)->{files};
        is_deeply( [ grep { my $entry = $files->{$_}; $entry->{stamp} !~ m/\A\d/xs } sort keys %$files ], [], 'with no entry that a document made, only the stamps of files' );
    }
    {
        local %Perl::Critic::Distribution::FOR;
        local %Perl::Critic::Distribution::DOCUMENT;
        my $calls = $one->{calls};
        my $dist  = $D->for_file( $file, cache_dir => $cache );
        my $got   = $dist->collected('one');
        is_deeply( $got->{$file}{subs}, ['go'], 'the next process, with no document, has what the file holds on disk' );
        is( $one->{calls}, $calls, 'from the cache, which kept the entry of the file on disk' );
        ok( !exists $got->{"$root/lib/Some/Fresh.pm"}, 'and nothing of the file that only a document held' );
        is( $dist->stash('one'), undef, 'nor the stash that was worked out from a document' );
    }

    $D->use_document( "$root/lib/Some/Fresh.pm", undef );
    {
        local %Perl::Critic::Distribution::FOR;
        my $dist = $D->for_file( $file, cache_dir => $cache );
        $dist->collected('one');
        my $calls = $one->{calls};
        $D->use_document( $file, undef );
        is_deeply( $dist->collected('one')->{$file}{subs}, ['go'], 'a document that is forgotten leaves what is on disk' );
        is( $one->{calls}, $calls, 'which the cache still had, so nothing is parsed' );
        ok( $dist->keep( one => { from => 'disk' } ), 'and keep writes the cache again' );
    }
};

subtest 'collected_from' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    local %Perl::Critic::Distribution::DOCUMENT;
    local %Perl::Critic::Distribution::FOR;
    my $root = dist();
    my $file = "$root/lib/Some.pm";
    my $one  = counter('one');
    my $dist = $D->for_file( $file, cache_dir => tempdir( CLEANUP => 1 ) );
    my $doc  = sub { return Perl::Critic::Document->new( -source => $_[0], '-filename-override' => $_[1] // $file ) };

    my $buffer = PPI::Document->new( \"package Some;\nsub typed { 2 }\n1;\n" );
    is( $dist->collected_from( one => $doc->($buffer) ), undef, 'nothing for a document when use_document holds none for its file' );
    is_deeply( \%Perl::Critic::Distribution::DOCUMENT, {}, 'and the question leaves no document behind for the file' );

    $D->use_document( "$root/lib/../lib/Some.pm", $buffer );
    is_deeply( $dist->collected_from( one => $doc->($buffer) ), { area => 'lib', subs => ['typed'] }, 'what the collector found in the document that use_document holds' );
    my $calls = $one->{calls};
    $dist->collected_from( one => $doc->($buffer) );
    is( $one->{calls}, $calls, 'and a second call collects nothing again' );

    my $other = PPI::Document->new( \"package Some;\nsub typed { 2 }\n1;\n" );
    is( $dist->collected_from( one => $doc->($other) ),                                    undef, 'nothing for another document of the same file, which the collector did not read' );
    is( $dist->collected_from( one => $doc->( $buffer, "$root/lib/Some/Thing.pm" ) ),      undef, 'nor for the document under the name of another file' );
    is( $dist->collected_from( one => Perl::Critic::Document->new( -source => $buffer ) ), undef, 'nor for a document with no file' );

    my $outside = PPI::Document->new( \"1;\n" );
    $D->use_document( "$root/templates/x.pl", $outside );
    is( $dist->collected_from( one => $doc->( $outside, "$root/templates/x.pl" ) ), undef, 'nor for a file that the distribution does not read' );

    like( exception { $dist->collected_from( none => $doc->($buffer) ) }, qr/No[ ]collector[ ]is[ ]registered[ ]as[ ]none/xs, 'and it dies on a name that is not registered' );
};

subtest 'a stash that checks the stamps it was worked out from' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    local %Perl::Critic::Distribution::DOCUMENT;
    my $root  = dist();
    my $cache = tempdir( CLEANUP => 1 );
    my $file  = "$root/lib/Some.pm";
    counter( 'checked', stash_checks_stamps => 1 );
    counter('plain');

    $D->use_document( $file, "package Some;\nsub typed { 2 }\n1;\n" );
    {
        local %Perl::Critic::Distribution::FOR;
        my $dist = $D->for_file( $file, cache_dir => $cache );
        my $seen = $dist->collected('checked');
        is_deeply( $seen->{$file}{subs}, ['typed'], 'the collectors read the document' );

        ok( !$dist->keep( plain => { from => 'buffer' } ), 'keep does not write the stash of a collector that does not check stamps' );
        my $written = cache_stamp($cache);
        ok( $dist->keep( checked => { stamp => $dist->stamp_of($file) } ), 'but writes the cache for one that does, while a document is in use' );
        isnt( cache_stamp($cache), $written, 'so the cache on disk changed' );
    }
    {
        local %Perl::Critic::Distribution::FOR;
        local %Perl::Critic::Distribution::DOCUMENT;
        my $dist = $D->for_file( $file, cache_dir => $cache );
        like( $dist->stash('checked')->{stamp}, qr/\Adocument:/xs, 'the next process reads that stash, with the stamp of the document in it' );
        is( $dist->stash('plain'), undef, 'and not the stash that was kept in the process only' );
        is_deeply( $dist->collected('checked')->{$file}{subs}, ['go'], 'and what it collected for the file is what is on disk, not what the document held' );
        unlike( $dist->stamp_of($file), qr/\Adocument:/xs, 'with the stamp of the file, which the stash does not match' );
    }

    # A child is a process that starts from the same count of documents, so
    # its next document is the one that would collide.
    local %Perl::Critic::Distribution::FOR;
    my $stamp = sub {
        my ($source) = @_;
        $D->use_document( $file, $source );
        return $D->for_file( $file, cache_dir => $cache )->stamp_of($file);
    };
    my ($child) = @{ run_in_children( [ sub { return $stamp->('sub child { 1 }') } ] ) };
    my $parent = $stamp->('sub parent { 1 }');
    like( $parent, qr/\Adocument:/xs, 'a document has a stamp of its own' );
    isnt( $child, $parent, 'and no document of another process has the stamp of a document of this one' );
};

subtest 'the cache of a root that is gone is removed' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    my $cache = tempdir( CLEANUP => 1 );
    counter('one');

    my $gone = dist();
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$gone/lib/Some.pm", cache_dir => $cache )->collected('one');
    }
    my ($gone_cache) = glob("$cache/*.json.gz");
    File::Path::remove_tree($gone);

    write_file( "$cache/notes.txt", 'mine' );

    my $kept = dist();
    {
        local %Perl::Critic::Distribution::FOR;
        $D->for_file( "$kept/lib/Some.pm", cache_dir => $cache )->collected('one');
    }
    ok( !-e $gone_cache,       'the next write removes it' );
    ok( -e "$cache/notes.txt", 'and leaves alone a file that is not a cache' );
    is( scalar( () = glob("$cache/*.json.gz") ), 1, 'and keeps the one whose root is there' );
};

subtest 'for_file, with the parameters of a policy' => sub {
    local %Perl::Critic::Distribution::FOR;
    local $ENV{XDG_CACHE_HOME} = tempdir( CLEANUP => 1 );
    my $file = dist() . '/lib/Some.pm';
    my $dir  = tempdir( CLEANUP => 1 );

    is( $D->for_file( $file, cache => 0, cache_dir => $dir ), $D->for_file( $file, cache_dir => undef ), 'cache off keeps no cache, whatever cache_dir says' );
    is( $D->for_file( $file, cache => 1, cache_dir => q{} ),  $D->for_file($file),                       'an empty cache_dir is the default' );
    is( $D->for_file( $file, cache => 1, cache_dir => $dir ), $D->for_file( $file, cache_dir => $dir ),  'and any other is that directory' );
    isnt( $D->for_file( $file, cache_dir => q{} ), $D->for_file($file), 'without cache, cache_dir is taken as it is' );

    my %param = map { $_->{name} => $_ } $D->policy_parameters();
    is_deeply( [ sort keys %param ], [qw{cache cache_dir}], 'a policy gets the two parameters' );
    is( $param{cache}{default_string},     '1', 'with the cache on' );
    is( $param{cache_dir}{default_string}, q{}, 'in the default directory' );
};

subtest 'called_by_perl' => sub {
    my %name = map { $_ => 1 } $D->called_by_perl();
    foreach my $called (qw{BEGIN DESTROY import AUTOLOAD BUILD FETCH}) {
        ok( $name{$called}, "$called is called by perl" );
    }
    ok( !$name{new}, 'and new is not, because code calls it' );
};

subtest 'walk' => sub {
    my $source = <<'END';
package Outer;
sub one { inner() }
sub Other::two { other() }
sub fwd;
after_fwd();
package Block { sub three { blocked() } }
back();
sub ::top { topped() }
END
    my @seen;
    $D->walk(
        PPI::Document->new( \$source ),
        sub {
            my ( $elem, $package, $sub ) = @_;
            push @seen, [ $elem->content(), $package, $sub ] if $elem->isa('PPI::Token::Word') && $elem->snext_sibling() && $elem->snext_sibling()->isa('PPI::Structure::List');
        },
    );
    is_deeply(
        \@seen,
        [
            [qw{inner Outer Outer::one}],
            [qw{other Outer Other::two}],
            [ 'after_fwd', 'Outer', undef ],
            [qw{blocked Block Block::three}],
            [ 'back', 'Outer', undef ],
            [qw{topped Outer main::top}],
        ],
        'each call is seen in source order, with its package and its sub'
    );

    my %packages;
    $D->walk( PPI::Document->new( \$source ), sub { $packages{ $_[0]->content() } = 1 if $_[0]->isa('PPI::Statement::Package') } );
    is( scalar keys %packages, 2, 'each package statement is seen' );

    my @in;
    $D->walk( PPI::Document->new( \'called()' ), sub { push @in, [ @_[ 1, 2 ] ] if $_[0]->isa('PPI::Token::Word') }, package => 'Some', sub => 'Some::it' );
    is_deeply( \@in, [ [qw{Some Some::it}] ], 'and the context of a fragment can be given' );
};

# Runs each job in a child process of its own, and reads its result back as
# JSON, as a runner that runs them at the same time must.
sub run_in_children {
    my ($jobs) = @_;
    my @running;
    foreach my $job (@$jobs) {
        my $pipe = IO::Pipe->new();
        my $pid  = fork() // die "Cannot fork: $!";
        if ( !$pid ) {
            $pipe->writer();
            print {$pipe} Cpanel::JSON::XS->new->allow_nonref->encode( scalar $job->() );
            $pipe->close();
            POSIX::_exit(0);
        }
        $pipe->reader();
        push @running, [ $pid, $pipe ];
    }
    my @results;
    foreach my $child (@running) {
        my ( $pid, $pipe ) = @$child;
        my $json = do { local $/; <$pipe> };
        $pipe->close();
        waitpid $pid, 0;
        push @results, Cpanel::JSON::XS->new->allow_nonref->decode($json);
    }
    return \@results;
}

subtest 'runner' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    local %Perl::Critic::Distribution::DOCUMENT;
    local $Perl::Critic::Distribution::RUNNER = $Perl::Critic::Distribution::RUNNER;
    my $root = dist();
    my $one  = counter('one');
    counter('two');

    is( $D->runner(), \&Perl::Critic::Distribution::run_serially, 'the default runs the jobs in this process' );
    like( exception { $D->runner('no') }, qr/code[ ]reference/xs, 'a runner must be code' );

    my @sizes;
    my $counting = sub {
        my ($jobs) = @_;
        push @sizes, scalar @$jobs;
        return Perl::Critic::Distribution::run_serially($jobs);
    };
    is( $D->runner($counting), $counting, 'runner sets the runner, and returns it' );

    my $serial;
    {
        local %Perl::Critic::Distribution::FOR;
        my $dist = $D->for_file( "$root/lib/Some.pm", cache_dir => undef );
        $serial = { one => $dist->collected('one'), two => $dist->collected('two') };
        is_deeply( \@sizes, [5], 'a file on disk is one job, which runs every collector on one parse' );

        $D->use_document( "$root/lib/Some.pm", PPI::Document->new( \"package Some;\nsub go { 1 }\n1;\n" ) );
        $dist->collected('one');
        is_deeply( \@sizes, [ 5, 2 ], 'and a document is a job for each collector, so its collectors can run at the same time' );
        $D->use_document( "$root/lib/Some.pm", undef );
    }

    $D->runner( \&run_in_children );
    {
        local %Perl::Critic::Distribution::FOR;
        my $calls = $one->{calls};
        my $dist  = $D->for_file( "$root/lib/Some.pm", cache_dir => undef );
        is_deeply( { one => $dist->collected('one'), two => $dist->collected('two') }, $serial, 'jobs run in child processes give what the jobs give in this one' );
        is( $one->{calls}, $calls, 'and they did run in the children' );
    }

    $D->runner(
        sub {
            return [ map { undef } @{ $_[0] } ];
        }
    );
    {
        local %Perl::Critic::Distribution::FOR;
        is_deeply( $D->for_file( "$root/lib/Some.pm", cache_dir => undef )->collected('one'), {}, 'a job that returns undef, as for a file that PPI cannot parse, leaves its file out' );
    }

    $D->runner( sub { die "no workers\n" } );
    {
        local %Perl::Critic::Distribution::FOR;
        like( exception { $D->for_file( "$root/lib/Some.pm", cache_dir => undef )->collected('one') }, qr/no[ ]workers/xs, 'and collected dies when the runner dies' );
    }
};

subtest 'load_cache' => sub {
    local %Perl::Critic::Distribution::COLLECTORS;
    my $root  = dist();
    my $cache = tempdir( CLEANUP => 1 );
    my $one   = counter('one');

    {
        local %Perl::Critic::Distribution::FOR;
        ok( !$D->for_file( "$root/lib/Some.pm", cache_dir => $cache )->load_cache(), 'there is nothing to read before a cache is written' );
    }
    {
        local %Perl::Critic::Distribution::FOR;
        my $dist = $D->for_file( "$root/lib/Some.pm", cache_dir => $cache );
        $dist->collected('one');
        $dist->keep( one => { worked => 'out' } );
    }

    local %Perl::Critic::Distribution::FOR;
    my $dist = $D->for_file( "$root/lib/Some.pm", cache_dir => $cache );
    ok( $dist->load_cache(), 'a new process reads the cache' );
    unlink glob("$cache/*.json.gz");

    my $calls = $one->{calls};
    write_file( "$root/lib/Some/Thing.pm", "package Some::Thing;\nsub it { 1 }\nsub more { 2 }\n1;\n" );
    my $got = $dist->collected('one');
    is( $one->{calls}, $calls + 1, 'and collected still compares the stamps, so it collects the file that changed, and only it' );
    is_deeply( $got->{"$root/lib/Some/Thing.pm"}{subs}, [qw{it more}],       'and has its new data' );
    is_deeply( $dist->stash('one'),                     { worked => 'out' }, 'and the stash that the cache held' );
    ok( !$dist->load_cache(), 'an object that refreshed does not read the cache again' );
};

done_testing();
