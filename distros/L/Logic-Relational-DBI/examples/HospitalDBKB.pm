package HospitalDBKB;

use v5.38;
use Logic::Relational::Syntax;
use Logic::Relational::DBI;

logic HospitalDBKB {
    description 'Hospital Staffing & Clinical Duty Roster Knowledge Base (DBI-backed)';
    program_version '1.0.0';

    # Notice: NO facts {} block. All base facts live in the SQL database.
    # Rules (IDB) and semantic metadata live cleanly here in Perl.

    predicate colleague => (
        doc  => 'Derived relation: two staff members assigned to the same department',
        args => ['person_a', 'person_b'],
    );

    #<<<
    rule colleague($a, $b) {
        fresh my $dept;
        department($a, $dept);
        department($b, $dept);
        $a !:= $b;
    }
    #>>>
};

sub bind_database ($class, %opts) {
    my $replace = delete $opts{replace} ? 1 : 0;

    my $db = Logic::Relational::DBI->new(
        program => 'HospitalDBKB',
        %opts,
    );

    my @specs = (
        {
            predicate => 'employee',
            table     => 'staff',
            columns   => ['name'],
            doc       => 'Hospital staff member (see on_leave/1 for staff currently unavailable)',
            args      => [{ name => 'name', type => 'string' }],
        },
        {
            predicate => 'role',
            table     => 'staff',
            columns   => ['name', 'role'],
            doc       => 'Clinical role classification (doctor, nurse, surgeon)',
            args      => ['name', 'title'],
        },
        {
            predicate => 'department',
            table     => 'staff',
            columns   => ['name', 'dept'],
            doc       => 'Assigned clinical department (e.g. ICU, Pediatrics, Emergency, Surgery)',
            args      => ['name', 'dept'],
        },
        {
            predicate => 'experience',
            table     => 'staff',
            columns   => ['name', 'years_exp'],
            doc       => 'Years of clinical experience for a staff member',
            args => [{ name => 'name', type => 'string' }, { name => 'years', type => 'integer' },],
        },
        {
            predicate => 'on_leave',
            table     => 'staff',
            columns   => ['name'],
            where     => { on_leave => 1 },
            doc       => 'Staff members currently unavailable on approved leave',
            args      => ['name'],
        },
        {
            predicate => 'salary_band',
            table     => 'staff',
            columns   => ['name', 'salary_band'],
            doc       => 'Internal HR payroll band (not exposed to MCP clients)',
            args      => ['name', 'band'],
            private   => 1,
        },
    );

    for my $spec (@specs) {
        $db->bind_table(%$spec, replace => $replace);
    }

    return $db;
}

if (defined $ENV{HOSPITAL_DB_DSN}) {
    __PACKAGE__->bind_database(
        dsn      => $ENV{HOSPITAL_DB_DSN},
        user     => $ENV{HOSPITAL_DB_USER},
        password => $ENV{HOSPITAL_DB_PASS},
    );
}

1;
