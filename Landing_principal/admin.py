from django.contrib import admin
from .models import Announcement, TransitionImage, Publication, PublicationSection

@admin.register(Announcement)
class AnnouncementAdmin(admin.ModelAdmin):
    list_display = ('id', 'description')

@admin.register(TransitionImage)
class TransitionImageAdmin(admin.ModelAdmin):
    list_display = ('id',)


@admin.register(PublicationSection)
class PublicationSectionAdmin(admin.ModelAdmin):
    list_display = ('name', 'order')
    ordering = ('order', 'name')


@admin.register(Publication)
class PublicationAdmin(admin.ModelAdmin):
    list_display = ('title', 'section', 'month', 'year', 'created_at')
    list_filter = ('section', 'year', 'month')
