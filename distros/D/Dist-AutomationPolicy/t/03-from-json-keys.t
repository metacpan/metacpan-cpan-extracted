use Test::File::ShareDir -share => {
    -dist => {
        "Dist-AutomationPolicy" => "share"
    }
};

use Test2::V0 -target => 'Dist::AutomationPolicy';

my %policy = (
    version                 => 1,
    distribution            => "Foo-Bar-v1.2.3",
    description             => "A policy",
    document                => "AI_POLICY.md",
    code_generation         => "toolchain",
    automated_contributions => "none",
    automated_actions       => "comment",
    models                  => ["some-model"],
);

subtest "all keys of the file format are kept" => sub {

    my $pol = Dist::AutomationPolicy->from_json( json => {%policy} );

    is $pol->data,     \%policy,                             "data";
    is $pol->filename, "CPAN-META/automation-policy.json", "default filename";

};

subtest "the file does not set its own filename" => sub {

    my $pol = Dist::AutomationPolicy->from_json( json => { %policy, filename => "../../other.json" } );

    is $pol->filename, "CPAN-META/automation-policy.json", "default filename";
    is $pol->data,     \%policy,                             "data";

};

subtest "the file does not select a template" => sub {

    my $pol = eval { Dist::AutomationPolicy->from_json( json => { %policy, template => "no_such_template" } ) };

    is $@, "", "no error";
    is $pol && $pol->data, \%policy, "data";

};

subtest "the constructor still accepts a filename" => sub {

    my $pol = Dist::AutomationPolicy->new( %policy, filename => "other.json" );

    is $pol->filename, "other.json", "filename";

};

done_testing;
