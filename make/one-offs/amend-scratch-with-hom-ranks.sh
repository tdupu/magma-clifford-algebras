#!/usr/bin/env bash
# amend-scratch-with-hom-ranks.sh
# Add a `hom_rank` column to scratch/gamma0-quaternion-positive-rank-small-index.md
# by looking up the homological_rank field (column 6 of the alphabetic LMFDB-Gamma0
# serialization) for each labeled row in DATA/gamma0/<order>/<label>.
#
# Entries whose gamma0 file has hom_rank=\N (never computed) are recorded as `tbd`.
#
# Run from magma/make/one-offs/ — paths are relative to that directory.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SCRATCH="$REPO_ROOT/scratch/gamma0-quaternion-positive-rank-small-index.md"
DATA_DIR="$REPO_ROOT/magma/DATA"

if [ ! -f "$SCRATCH" ]; then
    echo "ERROR: $SCRATCH not found" >&2
    exit 1
fi
if [ ! -d "$DATA_DIR/gamma0" ]; then
    echo "ERROR: $DATA_DIR/gamma0 not found" >&2
    exit 1
fi

perl - "$SCRATCH" "$DATA_DIR" <<'PERL'
use strict;
use warnings;

my ($path, $data_dir) = @ARGV;
open my $fh, '<', $path or die "open $path: $!";
my @lines = <$fh>;
close $fh;

sub lookup_hom_rank {
    my ($label) = @_;
    my @parts = split /\./, $label;
    return 'tbd' if @parts < 2;
    my $order = join('.', @parts[0 .. $#parts - 2]);
    my $fpath = "$data_dir/gamma0/$order/$label";
    return 'tbd' unless -f $fpath;
    open my $in, '<', $fpath or return 'tbd';
    my $line = <$in>;
    close $in;
    return 'tbd' unless defined $line;
    my @cols = split /\|/, $line;
    return 'tbd' if @cols < 6;
    my $h = $cols[5];
    $h =~ s/^\s+|\s+$//g;
    return 'tbd' if $h eq '\N' || $h eq '';
    return $h;
}

my $out = '';
for my $raw (@lines) {
    chomp(my $l = $raw);

    # Header row of a table: starts with "| Order | Rank | Index | pdet | Label | Abelianization |"
    if ($l =~ /^\|\s*Order\s*\|\s*Rank\s*\|\s*Index\s*\|\s*pdet\s*\|\s*Label\s*\|\s*Abelianization\s*\|\s*$/) {
        $out .= "| Order | Rank | Index | pdet | Label | Abelianization | hom_rank |\n";
        next;
    }
    # Alignment row immediately below header.
    if ($l =~ /^\|---\|---:\|---:\|---:\|---\|---\|\s*$/) {
        $out .= "|---|---:|---:|---:|---|---|---:|\n";
        next;
    }
    # Data row: 6 pipes in this layout, label is in column 5 (1-indexed) before
    # the trailing pipe. Append the hom_rank cell.
    if ($l =~ /^\|\s*3\.[^|]+\|.+\|.+\|.+\|\s*(\S+)\s*\|\s*\[[^\]]*\]\s*\|\s*$/) {
        my $label = $1;
        my $h = lookup_hom_rank($label);
        # Strip the trailing pipe and re-emit with hom_rank appended.
        $l =~ s/\s*\|\s*$/ | $h |/;
        $out .= "$l\n";
        next;
    }
    $out .= "$raw";
}

# Write back.
open my $wh, '>', $path or die "write $path: $!";
print $wh $out;
close $wh;

print STDERR "Amended $path\n";
PERL
