use ExtUtils::MakeMaker;
# See lib/ExtUtils/MakeMaker.pm for details of how to influence
# the contents of the Makefile that is written.
WriteMakefile(
    'NAME'         => 'File::Fingerprint::Span',
    'VERSION_FROM' => 'lib/File/Fingerprint/Span.pm', # finds $VERSION
    'ABSTRACT'     => 'Fingerprint large files quickly, and hash small files in full',
    'AUTHOR'       => 'Colin Faber <cfaber@fpsn.net>',
    'LICENSE'      => 'perl_5',
    'MIN_PERL_VERSION' => '5.008',
    'PREREQ_PM'    => {
        'Digest::CRC'      => 0,
        'Digest::MD5'      => 0,
        'Math::Random::MT' => 0,
    },
    'TEST_REQUIRES' => {
        'Test::More' => 0,
    },
    'dist'         => { COMPRESS => 'gzip', SUFFIX => 'gz' },
);

sub MY::test {
  package MY;
  my $make = shift->SUPER::test();
  $make =~ s/(PERL_DL_NONLAZY)=1/$1=0/g;
  return $make;
}
