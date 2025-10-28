#!/usr/bin/env python3
"""
Convert PDFs to clean markdown using olmOCR via DeepInfra API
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

def convert_page_with_olmocr(image):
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
    # Using the exact prompt that works on olmOCR web tool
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
        "max_tokens": 4096,  # Enough for most pages
        "temperature": 0.0   # Deterministic output
    }

    try:
        response = requests.post(API_URL, headers=headers, json=payload, timeout=60)
        response.raise_for_status()

        result = response.json()
        # Extract text from OpenAI Chat Completions response format
        markdown_text = result.get("choices", [{}])[0].get("message", {}).get("content", "")

        return markdown_text

    except requests.exceptions.RequestException as e:
        print(f"API error: {e}")
        return None

def convert_pdf_to_markdown(pdf_path, output_path):
    """
    Convert entire PDF to markdown using olmOCR
    """
    print(f"\nConverting: {pdf_path.name}")

    # Convert PDF to images
    images = convert_pdf_to_images(pdf_path)
    if not images:
        return False

    print(f"  Pages: {len(images)}")

    # Process each page
    all_markdown = []
    for i, image in enumerate(images, 1):
        print(f"  Processing page {i}/{len(images)}...", end=" ")

        markdown = convert_page_with_olmocr(image)
        if markdown:
            all_markdown.append(f"<!-- Page {i} -->\n\n{markdown}")
            print("✓")
        else:
            all_markdown.append(f"<!-- Page {i} - FAILED TO CONVERT -->")
            print("✗")

        # Rate limiting (be nice to the API)
        time.sleep(0.5)

    # Save combined markdown
    full_markdown = "\n\n---\n\n".join(all_markdown)
    output_path.write_text(full_markdown, encoding='utf-8')

    print(f"  Saved: {output_path}")
    return True

def main():
    """Main conversion pipeline"""

    # Check API key
    if not DEEPINFRA_API_KEY:
        print("ERROR: DEEPINFRA_API_KEY not found in .env file!")
        print("\nPlease add to .env:")
        print("DEEPINFRA_API_KEY=your_api_key_here")
        print("\nGet your key from: https://deepinfra.com/")
        return

    # Find all PDFs
    pdf_files = sorted(PDFS_DIR.rglob("*.pdf"))
    print(f"\n=== olmOCR PDF Conversion ===")
    print(f"Found {len(pdf_files)} PDFs")

    # Estimate cost
    total_pages_estimate = len(pdf_files) * 40  # Rough estimate: 40 pages/PDF
    estimated_cost = total_pages_estimate * 0.00015
    print(f"Estimated pages: ~{total_pages_estimate}")
    print(f"Estimated cost: ~${estimated_cost:.2f}")
    print()

    # Ask for confirmation
    response = input("Continue? (yes/no): ")
    if response.lower() not in ['yes', 'y']:
        print("Cancelled.")
        return

    # Convert each PDF
    successful = 0
    failed = 0

    for pdf_path in tqdm(pdf_files, desc="Converting PDFs"):
        # Create output path (same structure as input)
        relative_path = pdf_path.relative_to(PDFS_DIR)
        output_path = OUTPUT_DIR / relative_path.with_suffix('.md')
        output_path.parent.mkdir(parents=True, exist_ok=True)

        # Skip if already converted
        if output_path.exists():
            print(f"Skipping {pdf_path.name} (already converted)")
            successful += 1
            continue

        # Convert
        if convert_pdf_to_markdown(pdf_path, output_path):
            successful += 1
        else:
            failed += 1

    # Summary
    print(f"\n=== CONVERSION COMPLETE ===")
    print(f"Successful: {successful}")
    print(f"Failed: {failed}")
    print(f"Output directory: {OUTPUT_DIR}")

if __name__ == "__main__":
    main()
