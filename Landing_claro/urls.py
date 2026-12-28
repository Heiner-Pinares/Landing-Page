"""
URL configuration for Landing_claro project.

The `urlpatterns` list routes URLs to views. For more information please see:
    https://docs.djangoproject.com/en/5.1/topics/http/urls/
Examples:
Function views
    1. Add an import:  from my_app import views
    2. Add a URL to urlpatterns:  path('', views.home, name='home')
Class-based views
    1. Add an import:  from other_app.views import Home
    2. Add a URL to urlpatterns:  path('', Home.as_view(), name='home')
Including another URLconf
    1. Import the include() function: from django.urls import include, path
    2. Add a URL to urlpatterns:  path('blog/', include('blog.urls'))
"""
from django.contrib import admin
from django.urls import path
from django.conf import settings

from Landing_principal import views

urlpatterns = [
    path('admin/', admin.site.urls),
    path('', views.landing_page, name='landing_page'),
    path('announcements-history/', views.announcements_history, name='announcements_history'),
    path('conoce-mas/', views.my_view, name='conoce_mas'),
    path('buscar-persona/', views.find_person, name='buscar_personas'),
    path('publicaciones/gestionar/', views.publication_manage, name='publication_manage'),
    path('publicaciones/<int:pk>/descargar/', views.publication_download, name='publication_download'),
    path('api/ai/chat/', views.ai_chat, name='ai_chat'),
    path('api/ai/chat/history/', views.ai_chat_history, name='ai_chat_history'),
    path('api/ai/chat/clear/', views.ai_chat_clear, name='ai_chat_clear'),

]

if settings.DEBUG:
    from django.conf.urls.static import static
    urlpatterns += static(settings.MEDIA_URL, document_root=settings.MEDIA_ROOT)
