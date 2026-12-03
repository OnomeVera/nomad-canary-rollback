import unittest

from app import app as app_module


class TestNomadDemoApp(unittest.TestCase):

    def setUp(self):
        self.client = app_module.app.test_client()
        self.original_health = app_module.HEALTH_STATUS

    def tearDown(self):
        app_module.HEALTH_STATUS = self.original_health

    def test_home_endpoint(self):
        response = self.client.get("/")

        self.assertEqual(response.status_code, 200)

    def test_healthy_endpoint(self):
        app_module.HEALTH_STATUS = "healthy"

        response = self.client.get("/health")

        self.assertEqual(response.status_code, 200)

    def test_unhealthy_endpoint(self):
        app_module.HEALTH_STATUS = "unhealthy"

        response = self.client.get("/health")

        self.assertEqual(response.status_code, 503)


if __name__ == "__main__":
    unittest.main()