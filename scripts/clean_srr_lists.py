#!/usr/bin/env python3
"""
Clean SRR lists and create subspecies metadata CSV
This script processes the wild mouse genomes data and creates clean SRR lists
with one accession per line, plus a comprehensive metadata file.
"""

import pandas as pd
import re
import sys
from pathlib import Path

def clean_accession_string(acc_str):
    """
    Clean and split accession strings, handling various formats:
    - Single accessions: DRR271603
    - Multiple accessions: ERR019144; ERR019199; ERR019200
    - Mixed with URLs or other text
    """
    if pd.isna(acc_str) or acc_str == '' or acc_str == 'index':
        return []
    
    # Remove any URLs or non-accession text
    acc_str = str(acc_str)
    
    # Split by semicolon, comma, or whitespace
    accessions = re.split(r'[;,\s]+', acc_str.strip())
    
    # Filter valid accession patterns (SRR, ERR, DRR followed by numbers)
    valid_pattern = re.compile(r'^[SED]RR\d+$')
    clean_accessions = []
    
    for acc in accessions:
        acc = acc.strip()
        if valid_pattern.match(acc):
            clean_accessions.append(acc)
    
    return clean_accessions

def main():
    # Read the original CSV file
    df = pd.read_csv('/home/cxl/rodent_mt_seq/data/wild_mouse_genomes_data.csv')
    
    # Filter out rows with missing taxon information
    df = df[df['taxon'].notna() & (df['taxon'] != '')]
    
    # Define subspecies
    subspecies_mapping = {
        'cas': 'castaneus',
        'dom': 'domesticus', 
        'mus': 'musculus'
    }
    
    # Process each subspecies
    all_metadata = []
    
    for abbrev, full_name in subspecies_mapping.items():
        print(f"Processing M. m. {full_name} ({abbrev})...")
        
        # Filter data for this subspecies
        subspecies_data = df[df['taxon'] == abbrev].copy()
        
        # Clean SRR list for this subspecies
        srr_list = []
        
        for idx, row in subspecies_data.iterrows():
            # Get accessions from the accession_numbers column
            accessions = clean_accession_string(row['accession_numbers'])
            
            if accessions:
                # Add each accession with its metadata
                for acc in accessions:
                    srr_list.append(acc)
                    
                    # Create metadata entry
                    metadata_entry = {
                        'srr_accession': acc,
                        'sample_id': row['id'],
                        'subspecies': full_name,
                        'subspecies_abbrev': abbrev,
                        'sex': row['sex'] if pd.notna(row['sex']) and row['sex'] != '.' else 'unknown',
                        'country': row['country'],
                        'region': row['region'],
                        'locale': row['locale'],
                        'site': row['site'] if pd.notna(row['site']) and row['site'] != '.' else '',
                        'bam_url': row['bam_url'],
                        'bam_index_url': row['index_url'],
                        'ena_link': row['accession_links'] if pd.notna(row['accession_links']) else '',
                        'geographic_code': f"{row['country']}-{row['region']}-{row['locale']}" if pd.notna(row['locale']) else f"{row['country']}-{row['region']}"
                    }
                    all_metadata.append(metadata_entry)
        
        # Write clean SRR list
        srr_file = f'/home/cxl/rodent_mt_seq/data/{abbrev}_srr_list.txt'
        with open(srr_file, 'w') as f:
            for srr in sorted(set(srr_list)):  # Remove duplicates and sort
                f.write(f"{srr}\n")
        
        print(f"  - Created {srr_file} with {len(set(srr_list))} unique accessions")
    
    # Create comprehensive metadata CSV
    metadata_df = pd.DataFrame(all_metadata)
    metadata_df = metadata_df.sort_values(['subspecies', 'sample_id', 'srr_accession'])
    
    metadata_file = '/home/cxl/rodent_mt_seq/data/subspecies_meta.csv'
    metadata_df.to_csv(metadata_file, index=False)
    
    print(f"\nCreated {metadata_file} with {len(metadata_df)} total entries")
    
    # Print summary statistics
    print("\nSummary by subspecies:")
    summary = metadata_df.groupby('subspecies').agg({
        'srr_accession': 'count',
        'sample_id': 'nunique',
        'country': 'nunique'
    }).rename(columns={
        'srr_accession': 'total_accessions',
        'sample_id': 'unique_samples', 
        'country': 'countries'
    })
    
    print(summary)
    
    # Check for any problematic entries
    print("\nValidation:")
    total_samples = df[df['taxon'].isin(['cas', 'dom', 'mus'])].shape[0]
    total_metadata = len(metadata_df)
    print(f"Original samples: {total_samples}")
    print(f"Metadata entries: {total_metadata}")
    
    # Check for samples with no accessions
    samples_with_accessions = metadata_df['sample_id'].nunique()
    print(f"Samples with valid accessions: {samples_with_accessions}")
    
    if total_samples > samples_with_accessions:
        missing_samples = df[df['taxon'].isin(['cas', 'dom', 'mus']) & 
                           ~df['id'].isin(metadata_df['sample_id'])]
        print(f"Samples with no valid accessions: {len(missing_samples)}")
        if len(missing_samples) > 0:
            print("Missing samples:")
            for _, row in missing_samples.iterrows():
                print(f"  - {row['id']} ({row['taxon']}): '{row['accession_numbers']}'")

if __name__ == '__main__':
    main()

