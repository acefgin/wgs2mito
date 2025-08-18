#!/usr/bin/env bash
set -euo pipefail

OUTDIR="mito_results"
REF="reference_mt.fasta"

# Create output directories
mkdir -p "$OUTDIR"/{bam,vcf,consensus}

# Index reference once
samtools faidx "$REF"

# Create a copy of reference with chrM name for alignment compatibility
sed 's/>NC_005089.1/>chrM/' "$REF" > "$OUTDIR/reference_chrM.fasta"
samtools faidx "$OUTDIR/reference_chrM.fasta"

while read -r SRR; do
  echo ">>> Processing $SRR"

  # 1. Grab only mito reads, then sort & index BAM
  echo "  Extracting mitochondrial reads..."
  sam-dump --aligned-region chrM "$SRR" \
    | samtools view -b - > "$OUTDIR/bam/${SRR}_mito.unsorted.bam"
  
  # Check if we got any reads
  READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam")
  echo "  Extracted $READ_COUNT reads"
  
  if [ "$READ_COUNT" -eq 0 ]; then
    echo "  No chrM reads found, trying MT..."
    sam-dump --aligned-region MT "$SRR" \
      | samtools view -b - > "$OUTDIR/bam/${SRR}_mito.unsorted.bam"
    READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam")
    echo "  Extracted $READ_COUNT reads with MT"
  fi
  
  if [ "$READ_COUNT" -eq 0 ]; then
    echo "  WARNING: No mitochondrial reads found for $SRR - skipping"
    rm -f "$OUTDIR/bam/${SRR}_mito.unsorted.bam"
    continue
  fi
  
  samtools sort -o "$OUTDIR/bam/${SRR}_mito.bam" "$OUTDIR/bam/${SRR}_mito.unsorted.bam"
  rm "$OUTDIR/bam/${SRR}_mito.unsorted.bam"
  samtools index "$OUTDIR/bam/${SRR}_mito.bam"

  echo "  Final BAM contains $READ_COUNT reads"

  # 2. Call variants (haploid mito), bgzip + tabix index VCF
  echo "  Calling variants..."
  bcftools mpileup -f "$OUTDIR/reference_chrM.fasta" "$OUTDIR/bam/${SRR}_mito.bam" \
    | bcftools call -m --ploidy 1 -Oz -o "$OUTDIR/vcf/${SRR}.vcf.gz"
  bcftools index -t "$OUTDIR/vcf/${SRR}.vcf.gz"

  # 3. Build consensus FASTA using the chrM reference, then rename to include SRR code and reference
  echo "  Building consensus sequence..."
  bcftools consensus -f "$OUTDIR/reference_chrM.fasta" "$OUTDIR/vcf/${SRR}.vcf.gz" \
    | sed "s/>chrM/>$SRR NC_005089.1 Mus musculus mitochondrion, consensus/" > "$OUTDIR/consensus/${SRR}_consensus.fasta"

  # Show some stats
  VARIANT_COUNT=$(bcftools view -H "$OUTDIR/vcf/${SRR}.vcf.gz" | wc -l)
  echo "  Found $VARIANT_COUNT variants"

  echo ">>> Done $SRR"
done < "${1:-srr_list.txt}"

echo "All results saved in: $OUTDIR"
