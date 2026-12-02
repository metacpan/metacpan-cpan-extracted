package HospitalKB;

use v5.38;
use Logic::Relational::Syntax;

logic HospitalKB {
    description 'Hospital Staffing & Clinical Duty Roster Knowledge Base';
    program_version '1.0.0';

    predicate employee => (
        doc  => 'Active or inactive hospital staff member',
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

    predicate on_leave => (
        doc  => 'Staff members currently unavailable on approved leave',
        args => ['name'],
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

        on_leave('Bob');
        on_leave('Diana');
    }

    rule colleague($a, $b) {
        fresh my $dept;
        department($a, $dept);
        department($b, $dept);
        $a !: = $b;
    }
};

1;
