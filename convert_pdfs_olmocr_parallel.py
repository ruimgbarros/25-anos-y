#!/usr/bin/env python3
"""
Convert PDFs to clean markdown using olmOCR via DeepInfra API (PARALLEL VERSION)
Handles multi-column layouts correctly!
"""

import os
import json
import time
from pathlib import Path
from dotenv import load_dotenv
import requests
from tqdm import tqdm
import base64
from concurrent.futures import ThreadPoolExecutor, as_completed
import threading

# Load environment variables
load_dotenv()

# Configuration
DEEPINFRA_API_KEY = os.getenv("DEEPINFRA_API_KEY")
PDFS_DIR = Path("pdfs")
OUTPUT_DIR = Path("data/olmocr_markdown")
OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

# olmOCR API endpoint (DeepInfra - OpenAI compatible)
API_URL = "https://api.deepinfra.com/v1/openai/chat/completions"
MODEL = "allenai/olmOCR-7B-1025"

# Parallel processing settings
# System has 12 logical CPUs, 16GB RAM - can handle 20 workers easily
# Limit is DeepInfra API rate limits, not local hardware
MAX_WORKERS = 20  # Process 20 PDFs in parallel (was 5)
RATE_LIMIT_DELAY = 0.05  # 0.05s between pages (was 0.1s) - test API limits

# Thread-safe counter for progress
progress_lock = threading.Lock()
total_pages_processed = 0
total_pages_failed = 0

def convert_pdf_to_images(pdf_path):
    """
    Convert PDF to images (one per page) for olmOCR
    olmOCR expects images with longest dimension = 1024px
    """
    try:
        from pdf2image import convert_from_path

        # Convert PDF to images
        images = convert_from_path(
            pdf_path,
            dpi=150,  # Good quality
            fmt='PNG'
        )

        # Resize to olmOCR requirements (longest dimension = 1024)
        resized_images = []
        for img in images:
            width, height = img.size
            longest = max(width, height)
            scale = 1024 / longest
            new_size = (int(width * scale), int(height * scale))
            resized_img = img.resize(new_size)
            resized_images.append(resized_img)

        return resized_images

    except Exception as e:
        print(f"Error converting PDF {pdf_path}: {e}")
        return None

def image_to_base64(image):
    """Convert PIL Image to base64 string"""
    from io import BytesIO

    buffered = BytesIO()
    image.save(buffered, format="PNG")
    return base64.b64encode(buffered.getvalue()).decode('utf-8')

def convert_page_with_olmocr(image, retry_count=3):
    """
    Send image to olmOCR API and get markdown text
    Uses OpenAI Chat Completions compatible endpoint
    """
    headers = {
        "Authorization": f"Bearer {DEEPINFRA_API_KEY}",
        "Content-Type": "application/json"
    }

    # Convert image to base64
    image_b64 = image_to_base64(image)

    # API payload (OpenAI Chat Completions format)
    payload = {
        "model": MODEL,
        "messages": [
            {
                "role": "user",
                "content": [
                    {
                        "type": "text",
                        "text": "Attached is one page of a document that you must process. Just return the plain text representation of this document as if you were reading it naturally. Convert equations to LateX and tables to HTML.\nIf there are any figures or charts, label them with the following markdown syntax ![Alt text describing the contents of the figure](page_startx_starty_width_height.png)\nReturn your output as markdown, with a front matter section on top specifying values for the primary_language, is_rotation_valid, rotation_correction, is_table, and is_diagram parameters."
                    },
                    {
                        "type": "image_url",
                        "image_url": {
                            "url": f"data:image/png;base64,{image_b64}"
                        }
                    }
                ]
            }
        ],
        "max_tokens": 4096,
        "temperature": 0.0
    }

    for attempt in range(retry_count):
        try:
            response = requests.post(API_URL, headers=headers, json=payload, timeout=120)
            response.raise_for_status()

            result = response.json()
            markdown_text = result.get("choices", [{}])[0].get("message", {}).get("content", "")

            return markdown_text

        except requests.exceptions.RequestException as e:
            if attempt < retry_count - 1:
                time.sleep(2 ** attempt)  # Exponential backoff
                continue
            else:
                print(f"API error after {retry_count} attempts: {e}")
                return None

def convert_pdf_to_markdown(pdf_path, output_path):
    """
    Convert entire PDF to markdown using olmOCR
    """
    global total_pages_processed, total_pages_failed

    # Convert PDF to images
    images = convert_pdf_to_images(pdf_path)
    if not images:
        return False

    # Process each page
    all_markdown = []
    for i, image in enumerate(images, 1):
        markdown = convert_page_with_olmocr(image)

        with progress_lock:
            if markdown:
                all_markdown.append(f"<!-- Page {i} -->\n\n{markdown}")
                total_pages_processed += 1
            else:
                all_markdown.append(f"<!-- Page {i} - FAILED TO CONVERT -->")
                total_pages_failed += 1

        # Smaller rate limiting
        time.sleep(RATE_LIMIT_DELAY)

    # Save combined markdown
    full_markdown = "\n\n---\n\n".join(all_markdown)
    output_path.write_text(full_markdown, encoding='utf-8')

    return True

def process_single_pdf(pdf_path):
    """Process a single PDF (for parallel execution)"""
    # Create output path (same structure as input)
    relative_path = pdf_path.relative_to(PDFS_DIR)
    output_path = OUTPUT_DIR / relative_path.with_suffix('.md')
    output_path.parent.mkdir(parents=True, exist_ok=True)

    # Skip if already converted
    if output_path.exists():
        return {"status": "skipped", "path": pdf_path.name}

    # Convert
    try:
        if convert_pdf_to_markdown(pdf_path, output_path):
            return {"status": "success", "path": pdf_path.name}
        else:
            return {"status": "failed", "path": pdf_path.name}
    except Exception as e:
        return {"status": "error", "path": pdf_path.name, "error": str(e)}

def main():
    """Main conversion pipeline with parallel processing"""
    global total_pages_processed, total_pages_failed

    # Check API key
    if not DEEPINFRA_API_KEY:
        print("ERROR: DEEPINFRA_API_KEY not found in .env file!")
        print("\nPlease add to .env:")
        print("DEEPINFRA_API_KEY=your_api_key_here")
        print("\nGet your key from: https://deepinfra.com/")
        return

    # Find all PDFs
    pdf_files = sorted(PDFS_DIR.rglob("*.pdf"))
    print(f"\n=== olmOCR PDF Conversion (PARALLEL) ===")
    print(f"Found {len(pdf_files)} PDFs")
    print(f"Processing with {MAX_WORKERS} parallel workers")
    print(f"Rate limit delay: {RATE_LIMIT_DELAY}s between pages")

    # Estimate cost and time
    total_pages_estimate = len(pdf_files) * 40
    estimated_cost = total_pages_estimate * 0.00106  # Based on actual usage
    estimated_time_minutes = (total_pages_estimate * (RATE_LIMIT_DELAY + 2)) / 60 / MAX_WORKERS  # 2s avg API response
    print(f"\nEstimated pages: ~{total_pages_estimate}")
    print(f"Estimated cost: ~${estimated_cost:.2f}")
    print(f"Estimated time: ~{estimated_time_minutes:.1f} minutes ({estimated_time_minutes/60:.1f} hours)")
    print()

    # Ask for confirmation
    response = input("Continue? (yes/no): ")
    if response.lower() not in ['yes', 'y']:
        print("Cancelled.")
        return

    # Process PDFs in parallel
    successful = 0
    failed = 0
    skipped = 0
    errors = 0

    start_time = time.time()

    with ThreadPoolExecutor(max_workers=MAX_WORKERS) as executor:
        # Submit all tasks
        future_to_pdf = {executor.submit(process_single_pdf, pdf): pdf for pdf in pdf_files}

        # Process completed tasks with progress bar
        with tqdm(total=len(pdf_files), desc="Converting PDFs") as pbar:
            for future in as_completed(future_to_pdf):
                result = future.result()

                if result["status"] == "success":
                    successful += 1
                elif result["status"] == "skipped":
                    skipped += 1
                elif result["status"] == "failed":
                    failed += 1
                else:  # error
                    errors += 1
                    print(f"\nError processing {result['path']}: {result.get('error', 'Unknown')}")

                pbar.update(1)
                pbar.set_postfix({
                    'success': successful,
                    'skip': skipped,
                    'fail': failed,
                    'pages': total_pages_processed
                })

    elapsed_time = time.time() - start_time

    # Summary
    print(f"\n=== CONVERSION COMPLETE ===")
    print(f"Total time: {elapsed_time/60:.1f} minutes ({elapsed_time/3600:.1f} hours)")
    print(f"Successful: {successful}")
    print(f"Skipped: {skipped}")
    print(f"Failed: {failed}")
    print(f"Errors: {errors}")
    print(f"Pages processed: {total_pages_processed}")
    print(f"Pages failed: {total_pages_failed}")
    print(f"Output directory: {OUTPUT_DIR}")

if __name__ == "__main__":
    main()
