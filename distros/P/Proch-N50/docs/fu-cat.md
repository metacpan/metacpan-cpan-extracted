# NAME

fu-cat - concatenate FASTA or FASTQ files

# SYNOPSIS

    fu-cat [options] [FILE1 FILE2 FILE3...]

# DESCRIPTION

This program parses a list of FASTA/FASTQ files and concatenates them,
ensuring consistent output. Duplicate sequence names are renamed.
The output format is autodetected before execution: FASTA if at least one
input file is FASTA, otherwise FASTQ. When reading from STDIN without an
explicit format option, output defaults to FASTA; use `--fastq` to force
FASTQ. With `--fastq`, sequences without a quality string are skipped.

If no files are provided the program reads from STDIN; otherwise add a
`-` to the list of files to also read from STDIN.

# PARAMETERS

- _-s_, _--separator_

    When a second sequence with a name that was already printed is found,
    the program appends a progressive number separated by this string
    (for example `name.1`, `name.2`).
    Use `fu-rename` if you need more options.
    \[default: "."\]

- _-f_, _--fasta_

    Force FASTA output.

- _-q_, _--fastq_

    Force FASTQ output. Sequences without a quality string will be skipped.

- _-d_, _--dereplicate_

    Print each unique sequence only once.

- _-5_, _--rename-md5_

    Use with `-d`. Rename each sequence with the base64-encoded MD5 digest
    of its sequence.

- _-l_, _--minlen_ INT

    Do not print sequences shorter than INT.

- _-m_, _--maxlen_ INT

    Do not print sequences longer than INT.

- _-u_, _--uppercase_

    Print sequences in uppercase (applies to both FASTA and FASTQ output).

- _-w_, _--width_ INT

    Line width for output sequences. Specifying 0 prints each sequence on a
    single line (default: 0).

- _--verbose_

    Print more details.

- _--help_

    Display this help page.

- _--version_

    Print version and exit.

# MODERN ALTERNATIVE

This suite of tools has been superseded by **SeqFu**, a compiled
program providing faster and safer tools for sequence analysis.
This suite is maintained for the higher portability of Perl scripts
under certain circumstances.

SeqFu is available at [https://github.com/telatin/seqfu2](https://github.com/telatin/seqfu2), and
can be installed with BioConda `conda install -c bioconda seqfu`

# CITING

Telatin A, Fariselli P, Birolo G.
_SeqFu: A Suite of Utilities for the Robust and Reproducible Manipulation of Sequence Files_.
Bioengineering 2021, 8, 59. [https://doi.org/10.3390/bioengineering8050059](https://doi.org/10.3390/bioengineering8050059)
