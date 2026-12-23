use v5.40;
use ExtUtils::MakeMaker;

WriteMakefile
(
    qw
    (
        NAME                Object::Exercise
        VERSION             4.1.0
        ABSTRACT_FROM       lib/Object/Exercise.pm
        LICENSE             perl
        MIN_PERL_VERSION    v5.40.0
    )
  , AUTHOR      => 'Steven Lembark <lembark@wrkhors.com>'
  , PREREQ_PM   =>
    {
        # any version of these will be sufficient.

        map { ( $_ => 0 ) }
        qw
        (
            Carp
            List::Util
            Symbol
            Test::More
            Test2::Tools::Compare
            Time::HiRes
            YAML::XS
        )
    }
);
