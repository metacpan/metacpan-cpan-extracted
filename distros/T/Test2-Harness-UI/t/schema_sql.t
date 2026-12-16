# Test origin: AI
use Test2::V0;

use Test2::Harness::UI::ORM;

# share/schema/<dialect>.sql must be what author_tools/generate_schema_sql.sh writes from the ORM's DSL.
for my $dialect (qw/postgresql mysql mariadb sqlite/) {
    my $file = "share/schema/$dialect.sql";
    open(my $fh, '<:encoding(UTF-8)', $file) or die "Could not open '$file': $!";
    my $committed = do { local $/; <$fh> };

    is($committed, scalar(Test2::Harness::UI::ORM->build_sql(dialect => $dialect, pretty => 1)), "$file matches the DSL (run author_tools/generate_schema_sql.sh)");
}

done_testing;
