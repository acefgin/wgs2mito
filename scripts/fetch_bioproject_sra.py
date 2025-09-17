#!/usr/bin/env python3
"""
Generic SRA Accession Fetcher for Any BioProject

This script fetches SRA run accessions from any BioProject and filters them
by target strains specified by the user.

Usage:
    python fetch_bioproject_sra.py --bioproject PRJNA344413 --strains FRA18,GBR11,KHM07
    python fetch_bioproject_sra.py --bioproject PRJNA344413 --strains-file strains.txt
    python fetch_bioproject_sra.py --config config.yaml

Author: Generated for rodent mitochondrial sequencing pipeline
"""

import requests
import xml.etree.ElementTree as ET
import time
import re
import argparse
import json
import yaml
from collections import defaultdict
from pathlib import Path

class BioProjectSRAFetcher:
    """Fetches and organizes SRA accessions from BioProjects"""
    
    def __init__(self, max_retries=3, delay=1):
        self.max_retries = max_retries
        self.delay = delay
        self.base_url = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/"
    
    def fetch_sra_data(self, bioproject_id):
        """
        Fetch all SRA data from a BioProject using NCBI E-utilities
        
        Returns:
            dict: {run_accession: {experiment, title, strategy, source}}
        """
        print(f"Searching for SRA experiments in BioProject {bioproject_id}...")
        
        # Step 1: Search for SRA experiments
        experiment_ids = self._search_experiments(bioproject_id)
        if not experiment_ids:
            return {}
        
        print(f"Found {len(experiment_ids)} SRA experiments")
        
        # Step 2: Fetch detailed information
        all_data = self._fetch_experiment_details(experiment_ids)
        
        return all_data
    
    def _search_experiments(self, bioproject_id):
        """Search for SRA experiments linked to the BioProject"""
        search_url = f"{self.base_url}esearch.fcgi"
        search_params = {
            'db': 'sra',
            'term': f'{bioproject_id}[BioProject]',
            'retmax': 2000,
            'retmode': 'xml'
        }
        
        for attempt in range(self.max_retries):
            try:
                response = requests.get(search_url, params=search_params, timeout=30)
                response.raise_for_status()
                break
            except requests.RequestException as e:
                print(f"Search attempt {attempt + 1} failed: {e}")
                if attempt < self.max_retries - 1:
                    time.sleep(self.delay * (2 ** attempt))
                else:
                    raise
        
        # Parse search results
        root = ET.fromstring(response.content)
        id_list = root.find('.//IdList')
        if id_list is None:
            print("No results found!")
            return []
        
        return [id_elem.text for id_elem in id_list.findall('Id')]
    
    def _fetch_experiment_details(self, experiment_ids):
        """Fetch detailed information for experiments"""
        fetch_url = f"{self.base_url}efetch.fcgi"
        all_data = {}
        batch_size = 50
        
        for i in range(0, len(experiment_ids), batch_size):
            batch_ids = experiment_ids[i:i+batch_size]
            fetch_params = {
                'db': 'sra',
                'id': ','.join(batch_ids),
                'retmode': 'xml'
            }
            
            print(f"Fetching details for experiments {i+1}-{min(i+batch_size, len(experiment_ids))}...")
            
            for attempt in range(self.max_retries):
                try:
                    response = requests.get(fetch_url, params=fetch_params, timeout=60)
                    response.raise_for_status()
                    break
                except requests.RequestException as e:
                    print(f"Batch fetch attempt {attempt + 1} failed: {e}")
                    if attempt < self.max_retries - 1:
                        time.sleep(self.delay * (2 ** attempt))
                    else:
                        raise
            
            # Parse experiment details
            batch_data = self._parse_experiment_xml(response.content)
            all_data.update(batch_data)
            
            # Be nice to NCBI servers
            time.sleep(0.5)
        
        return all_data
    
    def _parse_experiment_xml(self, xml_content):
        """Parse XML response to extract run information"""
        root = ET.fromstring(xml_content)
        data = {}
        
        for exp_pkg in root.findall('.//EXPERIMENT_PACKAGE'):
            experiment = exp_pkg.find('.//EXPERIMENT')
            if experiment is not None:
                exp_accession = experiment.get('accession')
                title = experiment.find('.//TITLE')
                title_text = title.text if title is not None else ""
                
                # Get library strategy and source
                library_descriptor = experiment.find('.//LIBRARY_DESCRIPTOR')
                strategy = ""
                source = ""
                if library_descriptor is not None:
                    strat_elem = library_descriptor.find('.//LIBRARY_STRATEGY')
                    source_elem = library_descriptor.find('.//LIBRARY_SOURCE')
                    strategy = strat_elem.text if strat_elem is not None else ""
                    source = source_elem.text if source_elem is not None else ""
                
                # Find associated runs
                runs = exp_pkg.findall('.//RUN')
                for run in runs:
                    run_accession = run.get('accession')
                    if run_accession:
                        data[run_accession] = {
                            'experiment': exp_accession,
                            'title': title_text,
                            'strategy': strategy,
                            'source': source
                        }
        
        return data
    
    def filter_by_strains(self, all_data, target_strains, strain_patterns=None):
        """
        Filter SRA data by target strains
        
        Args:
            all_data: dict of all SRA data
            target_strains: list of strain names to look for
            strain_patterns: dict of {strain: regex_pattern} for custom matching
        
        Returns:
            dict: {strain: [list of matching accessions]}
        """
        strain_data = defaultdict(list)
        
        # Default patterns for common strain naming conventions
        if strain_patterns is None:
            strain_patterns = {}
        
        for run_acc, info in all_data.items():
            title = info['title']
            
            for strain in target_strains:
                # Check for exact match first
                if strain in title:
                    strain_data[strain].append({
                        'run': run_acc,
                        'experiment': info['experiment'],
                        'title': title,
                        'strategy': info['strategy'],
                        'source': info['source']
                    })
                # Check custom pattern if provided
                elif strain in strain_patterns:
                    pattern = strain_patterns[strain]
                    if re.search(pattern, title, re.IGNORECASE):
                        strain_data[strain].append({
                            'run': run_acc,
                            'experiment': info['experiment'],
                            'title': title,
                            'strategy': info['strategy'],
                            'source': info['source']
                        })
        
        return dict(strain_data)
    
    def write_results(self, strain_data, output_file, bioproject_id, 
                     strain_locations=None, max_per_strain=None, detailed=False):
        """Write results to file"""
        
        with open(output_file, 'w') as f:
            f.write(f"# SRA Run Accessions from BioProject {bioproject_id}\n")
            f.write(f"# Generated on {time.strftime('%Y-%m-%d %H:%M:%S')}\n")
            
            total_accessions = sum(len(accs) for accs in strain_data.values())
            f.write(f"# Total accessions found: {total_accessions}\n\n")
            
            for strain, accessions in strain_data.items():
                if max_per_strain:
                    accessions = accessions[:max_per_strain]
                
                location = ""
                if strain_locations and strain in strain_locations:
                    location = f" - {strain_locations[strain]}"
                
                f.write(f"# {strain} ({len(accessions)} accessions){location}\n")
                
                # Sort by strategy (WGS first, then others)
                def strategy_priority(item):
                    strategy = item['strategy'].upper()
                    if 'WGS' in strategy or 'GENOME' in strategy:
                        return 0
                    elif 'RAD' in strategy:
                        return 1
                    else:
                        return 2
                
                sorted_accessions = sorted(accessions, key=strategy_priority)
                
                for acc_info in sorted_accessions:
                    if detailed:
                        f.write(f"{acc_info['run']}\t# {acc_info['strategy']} - {acc_info['title']}\n")
                    else:
                        f.write(f"{acc_info['run']}\t# {acc_info['title']}\n")
                
                f.write("\n")
        
        return total_accessions

def load_config(config_file):
    """Load configuration from YAML or JSON file"""
    config_path = Path(config_file)
    
    if not config_path.exists():
        raise FileNotFoundError(f"Configuration file not found: {config_file}")
    
    with open(config_path, 'r') as f:
        if config_path.suffix.lower() in ['.yaml', '.yml']:
            return yaml.safe_load(f)
        elif config_path.suffix.lower() == '.json':
            return json.load(f)
        else:
            raise ValueError("Configuration file must be YAML (.yaml/.yml) or JSON (.json)")

def load_strains_from_file(strains_file):
    """Load strain list from file (one per line, # for comments)"""
    strains = []
    with open(strains_file, 'r') as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith('#'):
                strains.append(line)
    return strains

def main():
    parser = argparse.ArgumentParser(
        description='Fetch SRA accessions from any BioProject for specified strains',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
    # Basic usage with strain list
    python fetch_bioproject_sra.py --bioproject PRJNA344413 --strains FRA18,GBR11,KHM07
    
    # Load strains from file
    python fetch_bioproject_sra.py --bioproject PRJNA344413 --strains-file strains.txt
    
    # Use configuration file
    python fetch_bioproject_sra.py --config config.yaml
    
    # Detailed output with locations
    python fetch_bioproject_sra.py --bioproject PRJNA344413 --strains FRA18,GBR11 --detailed --max-per-strain 3

Configuration file example (config.yaml):
    bioproject: PRJNA344413
    strains:
      - FRA18
      - GBR11
      - KHM07
    strain_locations:
      FRA18: "LePuy, France"
      GBR11: "Liverpool, England"
    max_per_strain: 5
    detailed: true
    output: "results.txt"
        """
    )
    
    # Input options
    parser.add_argument('--bioproject', help='BioProject accession (e.g., PRJNA344413)')
    parser.add_argument('--strains', help='Comma-separated list of strain names')
    parser.add_argument('--strains-file', help='File containing strain names (one per line)')
    parser.add_argument('--config', help='Configuration file (YAML or JSON)')
    
    # Output options
    parser.add_argument('--output', default='sra_accessions.txt', help='Output file name')
    parser.add_argument('--max-per-strain', type=int, help='Maximum accessions per strain')
    parser.add_argument('--detailed', action='store_true', help='Include detailed information')
    
    # Advanced options
    parser.add_argument('--max-retries', type=int, default=3, help='Maximum API retry attempts')
    parser.add_argument('--delay', type=float, default=1, help='Delay between API calls (seconds)')
    
    args = parser.parse_args()
    
    # Load configuration
    config = {}
    if args.config:
        config = load_config(args.config)
    
    # Override config with command line arguments
    bioproject = args.bioproject or config.get('bioproject')
    if not bioproject:
        parser.error("BioProject accession required (--bioproject or in config file)")
    
    # Get target strains
    strains = []
    if args.strains:
        strains = [s.strip() for s in args.strains.split(',')]
    elif args.strains_file:
        strains = load_strains_from_file(args.strains_file)
    elif 'strains' in config:
        strains = config['strains']
    
    if not strains:
        parser.error("Target strains required (--strains, --strains-file, or in config)")
    
    # Other parameters
    output_file = args.output or config.get('output', 'sra_accessions.txt')
    max_per_strain = args.max_per_strain or config.get('max_per_strain')
    detailed = args.detailed or config.get('detailed', False)
    strain_locations = config.get('strain_locations', {})
    strain_patterns = config.get('strain_patterns', {})
    
    print(f"Fetching SRA accessions for BioProject: {bioproject}")
    print(f"Target strains: {', '.join(strains)}")
    print(f"Output file: {output_file}")
    
    try:
        # Initialize fetcher
        fetcher = BioProjectSRAFetcher(
            max_retries=args.max_retries or config.get('max_retries', 3),
            delay=args.delay or config.get('delay', 1)
        )
        
        # Fetch all SRA data
        all_data = fetcher.fetch_sra_data(bioproject)
        
        if not all_data:
            print("No SRA data found!")
            return 1
        
        print(f"\nTotal SRA runs found: {len(all_data)}")
        
        # Filter by target strains
        strain_data = fetcher.filter_by_strains(all_data, strains, strain_patterns)
        
        # Write results
        total_found = fetcher.write_results(
            strain_data, output_file, bioproject,
            strain_locations, max_per_strain, detailed
        )
        
        # Print summary
        print(f"\nResults written to: {output_file}")
        print(f"Total accessions found: {total_found}")
        print("\nSummary by strain:")
        for strain in strains:
            count = len(strain_data.get(strain, []))
            status = "✓" if count > 0 else "✗"
            print(f"  {strain}: {count} accessions {status}")
        
        # Show data type breakdown
        if total_found > 0:
            strategies = defaultdict(int)
            for strain_accs in strain_data.values():
                for acc in strain_accs:
                    strategy = acc['strategy'] or 'Unknown'
                    strategies[strategy] += 1
            
            print(f"\nData types found:")
            for strategy, count in sorted(strategies.items()):
                print(f"  {strategy}: {count} accessions")
        
        return 0
        
    except Exception as e:
        print(f"Error: {e}")
        import traceback
        traceback.print_exc()
        return 1

if __name__ == "__main__":
    exit(main())
