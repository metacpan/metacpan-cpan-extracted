package HospitalKB;

use v5.38;
use Logic::Relational::Syntax;

logic HospitalKB {
    description 'Hospital Staffing & Clinical Duty Roster Knowledge Base';
    program_version '1.0.0';

    predicate employee => (
        doc  => 'Hospital staff member (see on_leave/1 for staff currently unavailable)',
        args => ['name'],
    );

    predicate role => (
        doc  => 'Clinical role classification (doctor, nurse, surgeon)',
        args => ['name', 'title'],
    );

    predicate department => (
        doc  => 'Assigned clinical department (e.g. ICU, Pediatrics, Emergency, Surgery)',
        args => ['name', 'dept'],
    );

    predicate experience => (
        doc  => 'Years of clinical experience for a staff member',
        args => [{ name => 'name', type => 'string' }, { name => 'years', type => 'integer' },],
    );

    predicate on_leave => (
        doc  => 'Staff members currently unavailable on approved leave',
        args => ['name'],
    );

    predicate salary_band => (
        doc     => 'Internal HR payroll band (not exposed to MCP clients)',
        args    => ['name', 'band'],
        private => 1,
    );

    predicate colleague => (
        doc  => 'Derived relation: two staff members assigned to the same department',
        args => ['person_a', 'person_b'],
    );

    facts {
        employee('Alice');
        employee('Bob');
        employee('Charlie');
        employee('Diana');
        employee('Edward');
        employee('Fiona');

        role('Alice',   'doctor');
        role('Bob',     'doctor');
        role('Charlie', 'nurse');
        role('Diana',   'nurse');
        role('Edward',  'surgeon');
        role('Fiona',   'doctor');

        department('Alice',   'ICU');
        department('Bob',     'Pediatrics');
        department('Charlie', 'ICU');
        department('Diana',   'Emergency');
        department('Edward',  'Surgery');
        department('Fiona',   'ICU');

        experience('Alice',   12);
        experience('Bob',     5);
        experience('Charlie', 8);
        experience('Diana',   15);
        experience('Edward',  10);
        experience('Fiona',   11);

        on_leave('Bob');
        on_leave('Diana');

        salary_band('Alice',   'G8');
        salary_band('Bob',     'G6');
        salary_band('Charlie', 'G7');
        salary_band('Diana',   'G8');
        salary_band('Edward',  'G9');
        salary_band('Fiona',   'G8');
    }

    #<<<
    rule colleague($a, $b) {
        fresh my $dept;
        department($a, $dept);
        department($b, $dept);
        $a !:= $b;
    }
    #>>>
};

1;
