from django.contrib.auth.models import User
from django.test import TestCase
from django.urls import reverse

from .models import Publication, PublicationSection, TransitionImage


class PublicationLibraryTests(TestCase):
    def setUp(self):
        self.schedule = PublicationSection.objects.create(name='Cronogramas', order=1)
        self.news = PublicationSection.objects.create(name='Comunicados', order=2)
        Publication.objects.create(section=self.schedule, title='Enero', image='publications/enero.png', year=2027, month=1)
        Publication.objects.create(section=self.schedule, title='Febrero', image='publications/febrero.png', year=2027, month=2)
        Publication.objects.create(section=self.news, title='Aviso', image='publications/aviso.png', year=2027, month=2)

    def test_section_and_latest_period_are_selected(self):
        response = self.client.get(reverse('landing_page'))
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.context['selected_section'], self.schedule)
        self.assertEqual(response.context['selected_month'], 2)
        self.assertEqual([item.title for item in response.context['current_publications']], ['Febrero'])

    def test_history_and_sections_do_not_mix(self):
        response = self.client.get(reverse('landing_page'), {'section': self.schedule.pk, 'year': 2027, 'month': 1})
        self.assertEqual([item.title for item in response.context['current_publications']], ['Enero'])
        self.assertEqual(len(response.context['publication_periods']), 2)
        response = self.client.get(reverse('landing_page'), {'section': self.news.pk})
        self.assertEqual([item.title for item in response.context['current_publications']], ['Aviso'])
        self.assertEqual(len(response.context['publication_periods']), 1)

    def test_management_requires_permission(self):
        url = reverse('publication_manage')
        self.assertEqual(self.client.get(url).status_code, 302)
        staff = User.objects.create_user(username='staff', password='test', is_staff=True)
        self.client.force_login(staff)
        response = self.client.post(url, {'action': 'section_delete', 'section_id': self.schedule.pk})
        self.assertEqual(response.status_code, 403)
        self.assertTrue(PublicationSection.objects.filter(pk=self.schedule.pk).exists())

    def test_section_with_publications_cannot_be_deleted(self):
        admin = User.objects.create_superuser(username='admin', password='test', email='admin@example.com')
        self.client.force_login(admin)
        response = self.client.post(reverse('publication_manage'), {'action': 'section_delete', 'section_id': self.schedule.pk})
        self.assertEqual(response.status_code, 302)
        self.assertTrue(PublicationSection.objects.filter(pk=self.schedule.pk).exists())

    def test_admin_can_create_a_section(self):
        admin = User.objects.create_superuser(username='admin', password='test', email='admin@example.com')
        self.client.force_login(admin)
        self.assertEqual(self.client.get(reverse('publication_manage')).status_code, 200)
        response = self.client.post(reverse('publication_manage'), {'action': 'section_create', 'section-name': 'Procedimientos', 'section-order': '3'})
        self.assertEqual(response.status_code, 302)
        self.assertTrue(PublicationSection.objects.filter(name='Procedimientos', order=3).exists())

    def test_admin_can_move_publication_without_replacing_image(self):
        admin = User.objects.create_superuser(username='admin', password='test', email='admin@example.com')
        self.client.force_login(admin)
        publication = Publication.objects.get(title='Enero')
        response = self.client.post(reverse('publication_manage'), {
            'action': 'publication_update',
            'publication_id': publication.pk,
            'publication-section': self.news.pk,
            'publication-year': '2026',
            'publication-month': '12',
            'publication-title': 'Nueva versión',
        })
        self.assertEqual(response.status_code, 302)
        publication.refresh_from_db()
        self.assertEqual((publication.section, publication.year, publication.month, publication.title), (self.news, 2026, 12, 'Nueva versión'))
        self.assertEqual(publication.image.name, 'publications/enero.png')


class ExistingImagesTests(TestCase):
    def test_existing_transition_images_appear_in_the_library(self):
        TransitionImage.objects.create(image='transitions/cronograma_mayo.png')
        response = self.client.get(reverse('landing_page'))
        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.context['legacy_selected'])
        self.assertContains(response, 'transitions/cronograma_mayo.png')
        self.assertContains(response, 'Cronogramas anteriores')
        self.assertNotContains(response, 'class="carousel-container"')

    def test_existing_images_remain_available_after_new_publications(self):
        TransitionImage.objects.create(image='transitions/cronograma_mayo.png')
        section = PublicationSection.objects.create(name='Comunicados')
        Publication.objects.create(section=section, title='Nuevo', image='publications/nuevo.png', year=2027, month=1)
        response = self.client.get(reverse('landing_page'), {'section': 'legacy'})
        self.assertTrue(response.context['legacy_selected'])
        self.assertContains(response, 'transitions/cronograma_mayo.png')
        self.assertNotContains(response, 'publications/nuevo.png')
