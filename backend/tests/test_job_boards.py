"""Employer job-board collectors keep only internships and link to the employer."""
import asyncio

import httpx

from app.collectors.sources import GreenhouseCollector, LeverCollector, is_internship


def _client(payload):
    return httpx.AsyncClient(transport=httpx.MockTransport(lambda request: httpx.Response(200, json=payload)))


def test_internship_titles_are_told_apart_from_full_time_jobs():
    assert is_internship("Software Engineering Intern")
    assert is_internship("Summer Internship - Data")
    assert is_internship("Graduate Trainee")
    assert is_internship("Engineer", "Intern")  # Lever commitment field
    assert not is_internship("Internal Tools Engineer")
    assert not is_internship("Senior Software Engineer")


def test_greenhouse_keeps_internships_with_the_employer_link():
    payload = {"jobs": [
        {"id": 1, "title": "Software Engineer Intern", "absolute_url": "https://example.com/jobs/1",
         "location": {"name": "Bengaluru, India"}, "first_published": "2026-12-01T10:00:00-05:00"},
        {"id": 2, "title": "Staff Engineer", "absolute_url": "https://example.com/jobs/2",
         "location": {"name": "Remote"}},
        {"id": 3, "title": "Data Intern", "absolute_url": "http://example.com/insecure",
         "location": {"name": "Remote"}},
    ]}
    collector = GreenhouseCollector("sample", "Sample Co", "example.com")

    async def run():
        async with _client(payload) as client:
            return await collector.fetch(client)

    items = asyncio.run(run())
    assert [i.title for i in items] == ["Software Engineer Intern"]
    item = items[0]
    assert item.url == "https://example.com/jobs/1" and item.category_hint == "internship"
    assert item.organizer == "Sample Co" and item.location == "Bengaluru, India"
    assert item.published_at == "2026-12-01T10:00:00-05:00" and item.external_id == "sample:1"
    assert "example.com" in collector.trusted_hosts


def test_lever_uses_commitment_and_hosted_url():
    payload = [
        {"id": "a", "text": "Product Analyst", "hostedUrl": "https://jobs.lever.co/sample/a",
         "categories": {"commitment": "Intern", "location": "Noida"}, "createdAt": 1766000000000,
         "descriptionPlain": "Work with the product team."},
        {"id": "b", "text": "Engineering Manager", "hostedUrl": "https://jobs.lever.co/sample/b",
         "categories": {"commitment": "Full-time", "location": "Noida"}, "createdAt": 1766000000000},
    ]
    collector = LeverCollector("sample", "Sample Co")

    async def run():
        async with _client(payload) as client:
            return await collector.fetch(client)

    items = asyncio.run(run())
    assert [i.title for i in items] == ["Product Analyst"]
    assert items[0].url == "https://jobs.lever.co/sample/a"
    assert items[0].published_at and items[0].external_id == "sample:a"
