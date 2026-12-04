"""
WSGI config for Landing_claro project.

It exposes the WSGI callable as a module-level variable named ``application``.

For more information on this file, see
https://docs.djangoproject.com/en/5.1/howto/deployment/wsgi/
"""

import os

from django.conf import settings
from django.core.wsgi import get_wsgi_application
from whitenoise import WhiteNoise

os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'Landing_claro.settings')

django_application = get_wsgi_application()

# WhiteNoiseMiddleware serves collected static assets. This outer instance
# keeps the existing announcement/media files available when Waitress is used
# directly without IIS. Media is never cached and new files are discovered
# without restarting the portal.
application = WhiteNoise(
    django_application,
    root=str(settings.MEDIA_ROOT),
    prefix=settings.MEDIA_URL,
    autorefresh=True,
    max_age=0,
)
