#!/usr/bin/env python3
"""
Script to fetch all information and links from the Wild Mouse Genomes Project table.
URL: https://andrewparkermorgan.github.io/wmgp/#samples

This script scrapes the table containing sample information, BAM file links,
index files, and accession numbers for wild mouse genome sequences.
"""

import requests
from bs4 import BeautifulSoup
import pandas as pd
import re
import sys
from urllib.parse import urljoin
import time
from typing import List, Dict, Optional

def fetch_page_content(url: str) -> Optional[BeautifulSoup]:
    """
    Fetch the webpage content and return BeautifulSoup object.
    
    Args:
        url: The URL to fetch
        
    Returns:
        BeautifulSoup object or None if failed
    """
    try:
        print(f"Fetching page: {url}")
        headers = {
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36'
        }
        response = requests.get(url, headers=headers, timeout=30)
        response.raise_for_status()
        
        soup = BeautifulSoup(response.content, 'html.parser')
        return soup
        
    except requests.RequestException as e:
        print(f"Error fetching page: {e}")
        return None

def extract_links_from_cell(cell) -> List[str]:
    """
    Extract all links from a table cell.
    
    Args:
        cell: BeautifulSoup table cell element
        
    Returns:
        List of URLs found in the cell
    """
    links = []
    for link in cell.find_all('a', href=True):
        links.append(link['href'])
    return links

def extract_accession_info(cell) -> Dict[str, List[str]]:
    """
    Extract accession numbers and their corresponding links.
    
    Args:
        cell: BeautifulSoup table cell containing accession information
        
    Returns:
        Dictionary with accession numbers and links
    """
    accessions = []
    accession_links = []
    
    for link in cell.find_all('a', href=True):
        accession_text = link.get_text(strip=True)
        accession_url = link['href']
        accessions.append(accession_text)
        accession_links.append(accession_url)
    
    return {
        'accession_numbers': accessions,
        'accession_links': accession_links
    }

def parse_table_data(soup: BeautifulSoup) -> List[Dict]:
    """
    Parse the main table containing sample information.
    
    Args:
        soup: BeautifulSoup object of the webpage
        
    Returns:
        List of dictionaries containing sample data
    """
    samples = []
    
    # Find the table containing the sample data
    table = soup.find('table')
    if not table:
        print("Error: Could not find the main table on the page")
        return samples
    
    # Get table headers
    headers = []
    header_row = table.find('tr')
    if header_row:
        for th in header_row.find_all(['th', 'td']):
            headers.append(th.get_text(strip=True).lower())
    
    print(f"Found table headers: {headers}")
    
    # Process each data row
    rows = table.find_all('tr')[1:]  # Skip header row
    print(f"Found {len(rows)} data rows")
    
    for i, row in enumerate(rows):
        cells = row.find_all(['td', 'th'])
        
        if len(cells) < len(headers):
            print(f"Warning: Row {i+1} has fewer cells than headers")
            continue
        
        sample_data = {}
        
        for j, cell in enumerate(cells):
            if j >= len(headers):
                break
                
            header = headers[j]
            cell_text = cell.get_text(strip=True)
            
            # Handle different types of data based on header
            if header == 'bam':
                bam_links = extract_links_from_cell(cell)
                sample_data['bam_url'] = bam_links[0] if bam_links else ''
                sample_data['bam_text'] = cell_text
                
            elif header == 'index':
                index_links = extract_links_from_cell(cell)
                sample_data['index_url'] = index_links[0] if index_links else ''
                sample_data['index_text'] = cell_text
                
            elif header == 'accessions':
                accession_info = extract_accession_info(cell)
                sample_data['accession_numbers'] = '; '.join(accession_info['accession_numbers'])
                sample_data['accession_links'] = '; '.join(accession_info['accession_links'])
                sample_data['accessions_text'] = cell_text
                
            else:
                # For regular text fields
                sample_data[header] = cell_text
        
        samples.append(sample_data)
        
        # Progress indicator
        if (i + 1) % 50 == 0:
            print(f"Processed {i + 1} samples...")
    
    return samples

def save_to_csv(data: List[Dict], filename: str):
    """
    Save the extracted data to a CSV file.
    
    Args:
        data: List of sample dictionaries
        filename: Output CSV filename
    """
    if not data:
        print("No data to save")
        return
    
    df = pd.DataFrame(data)
    df.to_csv(filename, index=False)
    print(f"Data saved to {filename}")
    print(f"Total samples: {len(data)}")
    print(f"Columns: {list(df.columns)}")

def create_download_script(data: List[Dict], script_filename: str):
    """
    Create a bash script to download all BAM files.
    
    Args:
        data: List of sample dictionaries
        script_filename: Output script filename
    """
    if not data:
        print("No data to create download script")
        return
    
    with open(script_filename, 'w') as f:
        f.write("#!/bin/bash\n")
        f.write("# Script to download all BAM files from Wild Mouse Genomes Project\n")
        f.write("# Generated automatically\n\n")
        f.write("mkdir -p wild_mouse_bam_files\n")
        f.write("cd wild_mouse_bam_files\n\n")
        
        for sample in data:
            if 'bam_url' in sample and sample['bam_url']:
                sample_id = sample.get('id', 'unknown')
                bam_url = sample['bam_url']
                f.write(f"echo 'Downloading {sample_id}...'\n")
                f.write(f"wget -c '{bam_url}'\n\n")
        
        f.write("echo 'Download complete!'\n")
    
    print(f"Download script created: {script_filename}")

def main():
    """Main function to orchestrate the scraping process."""
    url = "https://andrewparkermorgan.github.io/wmgp/#samples"
    
    print("Wild Mouse Genomes Project Data Fetcher")
    print("=" * 50)
    
    # Fetch the webpage
    soup = fetch_page_content(url)
    if not soup:
        print("Failed to fetch webpage. Exiting.")
        sys.exit(1)
    
    # Parse the table data
    print("\nParsing table data...")
    samples = parse_table_data(soup)
    
    if not samples:
        print("No sample data found. Exiting.")
        sys.exit(1)
    
    # Save to CSV
    csv_filename = "wild_mouse_genomes_data.csv"
    save_to_csv(samples, csv_filename)
    
    # Create download script
    script_filename = "download_wild_mouse_bams.sh"
    create_download_script(samples, script_filename)
    
    # Print summary statistics
    print("\n" + "=" * 50)
    print("SUMMARY")
    print("=" * 50)
    
    if samples:
        # Count by taxon
        taxon_counts = {}
        for sample in samples:
            taxon = sample.get('taxon', 'unknown')
            taxon_counts[taxon] = taxon_counts.get(taxon, 0) + 1
        
        print(f"Total samples: {len(samples)}")
        print("Samples by taxon:")
        for taxon, count in sorted(taxon_counts.items()):
            print(f"  {taxon}: {count}")
        
        # Count samples with BAM files
        bam_count = sum(1 for s in samples if s.get('bam_url'))
        print(f"Samples with BAM files: {bam_count}")
        
        # Count samples with accessions
        acc_count = sum(1 for s in samples if s.get('accession_numbers'))
        print(f"Samples with accession numbers: {acc_count}")

if __name__ == "__main__":
    main()
