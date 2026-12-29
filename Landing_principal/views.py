import hashlib
import json
import time
import uuid

from django.conf import settings
from django.core.cache import cache
from django.http import JsonResponse
from django.shortcuts import render
from django.shortcuts import get_object_or_404, redirect
from django.contrib import messages
from django.contrib.auth.decorators import login_required
from django.db.models import Count
from django.http import FileResponse, HttpResponseForbidden
from .forms import PublicationForm, SectionForm
from django.views.decorators.http import require_GET, require_POST

from .models import Announcement, TransitionImage, Publication, PublicationSection
from .services.ai_service import (
    AssistantConnectionError,
    AssistantDisabled,
    AssistantNotConfigured,
    AssistantRateLimited,
    AssistantTimeout,
    AssistantUpstreamError,
    ask_power_automate,
)


SESSION_HISTORY_KEY = 'ai_assistant_history'
SESSION_CONVERSATION_KEY = 'ai_assistant_conversation_id'
SESSION_CLIENT_KEY = 'ai_assistant_client_id'


def landing_page(request):
    announcement = Announcement.objects.last()
    transition_images = list(TransitionImage.objects.all())
    sections = list(PublicationSection.objects.annotate(publication_count=Count('publications')))
    requested_section = request.GET.get('section')
    matched_section = next((section for section in sections if str(section.pk) == requested_section), None)
    legacy_selected = bool(transition_images) and (
        requested_section == 'legacy' or
        (not requested_section and not Publication.objects.exists())
    )
    selected = None if legacy_selected else (matched_section or (sections[0] if sections else None))
    publications = Publication.objects.filter(section=selected) if selected else Publication.objects.none()
    periods = list(publications.values('year', 'month').distinct().order_by('-year', '-month'))
    try:
        year = int(request.GET.get('year', periods[0]['year'] if periods else 0))
        month = int(request.GET.get('month', periods[0]['month'] if periods else 0))
    except ValueError:
        year, month = (periods[0]['year'], periods[0]['month']) if periods else (0, 0)
    current_publications = list(publications.filter(year=year, month=month))
    return render(request, 'landing_page2.html', {
        'announcement': announcement,
        'transition_images': transition_images,
        'legacy_selected': legacy_selected,
        'publication_sections': sections,
        'selected_section': selected,
        'publication_periods': periods,
        'current_publications': current_publications,
        'selected_year': year,
        'selected_month': month,
        'can_edit_publications': request.user.is_staff and any(request.user.has_perm(f'Landing_principal.{permission}_{model}') for model in ('publication', 'publicationsection') for permission in ('add', 'change', 'delete')),
    })


@login_required(login_url='/admin/login/')
def publication_manage(request):
    if not request.user.is_staff or not any(request.user.has_perm(f'Landing_principal.{permission}_{model}') for model in ('publication', 'publicationsection') for permission in ('add', 'change', 'delete')):
        return HttpResponseForbidden('No autorizado.')
    action = request.POST.get('action') if request.method == 'POST' else None
    section_form = SectionForm(request.POST or None, prefix='section')
    publication_form = PublicationForm(request.POST or None, request.FILES or None, prefix='publication')
    if action == 'section_create' and request.user.has_perm('Landing_principal.add_publicationsection') and section_form.is_valid():
        section_form.save()
        messages.success(request, 'Sección creada.')
        return redirect('landing_page')
    if action == 'publication_create' and request.user.has_perm('Landing_principal.add_publication') and publication_form.is_valid():
        publication_form.save()
        messages.success(request, 'Publicación agregada.')
        return redirect('landing_page')
    if action == 'section_update' and request.user.has_perm('Landing_principal.change_publicationsection'):
        section = get_object_or_404(PublicationSection, pk=request.POST.get('section_id'))
        section_form = SectionForm(request.POST, instance=section, prefix='section')
        if section_form.is_valid():
            section_form.save()
            messages.success(request, 'Sección actualizada.')
            return redirect('landing_page')
    if action == 'section_delete' and request.user.has_perm('Landing_principal.delete_publicationsection'):
        section = get_object_or_404(PublicationSection, pk=request.POST.get('section_id'))
        if section.publications.exists():
            messages.error(request, 'No se puede eliminar una sección con publicaciones.')
        else:
            section.delete()
            messages.success(request, 'Sección eliminada.')
        return redirect('landing_page')
    if action == 'publication_update' and request.user.has_perm('Landing_principal.change_publication'):
        publication = get_object_or_404(Publication, pk=request.POST.get('publication_id'))
        publication_form = PublicationForm(request.POST, request.FILES, instance=publication, prefix='publication')
        if publication_form.is_valid():
            publication_form.save()
            messages.success(request, 'Publicación actualizada.')
            return redirect('landing_page')
    if action == 'publication_delete' and request.user.has_perm('Landing_principal.delete_publication'):
        publication = get_object_or_404(Publication, pk=request.POST.get('publication_id'))
        publication.delete()
        messages.success(request, 'Publicación eliminada.')
        return redirect('landing_page')
    if request.method == 'POST' and not ((action in {'section_create', 'section_update'} and section_form.errors) or (action in {'publication_create', 'publication_update'} and publication_form.errors)):
        return HttpResponseForbidden('Operación no autorizada.')
    return render(request, 'publication_manage.html', {'section_form': section_form, 'publication_form': publication_form, 'sections': PublicationSection.objects.all(), 'publications': Publication.objects.select_related('section')[:100]})


def publication_download(request, pk):
    publication = get_object_or_404(Publication, pk=pk)
    return FileResponse(publication.image.open('rb'), as_attachment=True, filename=publication.image.name.rsplit('/', 1)[-1])


def announcements_history(request):
    announcements = Announcement.objects.order_by('-created_at')
    return render(
        request,
        'announcements_history.html',
        {'announcements': announcements},
    )


def my_view(request):
    announcement = Announcement.objects.last()
    transition_images = TransitionImage.objects.all()
    return render(request, 'conoce_mas.html', {
        'announcement': announcement,
        'transition_images': transition_images,
    })


def find_person(request):
    return render(request, 'buscar_personas.html')


def _error(message, status):
    return JsonResponse({'success': False, 'error': message}, status=status)


def _access_error(request):
    if not settings.AI_ASSISTANT_ENABLED:
        return _error('El asistente se encuentra desactivado.', 503)

    requires_identity = (
        settings.AI_ASSISTANT_REQUIRE_LOGIN
        or bool(settings.AI_ASSISTANT_ALLOWED_GROUPS)
    )
    if requires_identity and not request.user.is_authenticated:
        return _error('Debes iniciar sesión para usar el asistente.', 401)

    if settings.AI_ASSISTANT_ALLOWED_GROUPS:
        has_group = request.user.groups.filter(
            name__in=settings.AI_ASSISTANT_ALLOWED_GROUPS,
        ).exists()
        if not has_group and not request.user.is_superuser:
            return _error('No tienes permiso para usar el asistente.', 403)
    return None


def _conversation_id(request):
    conversation_id = request.session.get(SESSION_CONVERSATION_KEY)
    if not conversation_id:
        conversation_id = str(uuid.uuid4())
        request.session[SESSION_CONVERSATION_KEY] = conversation_id
    return conversation_id


def _request_identity(request):
    if request.user.is_authenticated:
        raw_identity = f'user:{request.user.pk}'
    else:
        client_id = request.session.get(SESSION_CLIENT_KEY)
        if not client_id:
            client_id = str(uuid.uuid4())
            request.session[SESSION_CLIENT_KEY] = client_id
        raw_identity = f'session:{client_id}'
    return hashlib.sha256(raw_identity.encode('utf-8')).hexdigest()


def _rate_limit_exceeded(identity):
    bucket = int(time.time() // settings.AI_RATE_LIMIT_WINDOW)
    cache_key = f'ai-rate:{identity}:{bucket}'
    if cache.add(
        cache_key,
        1,
        timeout=settings.AI_RATE_LIMIT_WINDOW + 2,
    ):
        return False
    try:
        requests_in_window = cache.incr(cache_key)
    except ValueError:
        cache.set(
            cache_key,
            1,
            timeout=settings.AI_RATE_LIMIT_WINDOW + 2,
        )
        requests_in_window = 1
    return requests_in_window > settings.AI_RATE_LIMIT_REQUESTS


@require_POST
def ai_chat(request):
    access_error = _access_error(request)
    if access_error:
        return access_error

    if request.content_type != 'application/json':
        return _error('La solicitud debe enviarse en formato JSON.', 400)

    try:
        payload = json.loads(request.body.decode('utf-8'))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return _error('El contenido JSON no es válido.', 400)

    question = payload.get('pregunta') if isinstance(payload, dict) else None
    if not isinstance(question, str) or not question.strip():
        return _error('Escribe una consulta antes de enviarla.', 422)

    question = question.strip()
    if len(question) > settings.AI_MAX_INPUT_LENGTH:
        return _error(
            f'La consulta supera el límite de '
            f'{settings.AI_MAX_INPUT_LENGTH} caracteres.',
            422,
        )

    identity = _request_identity(request)
    if _rate_limit_exceeded(identity):
        return _error(
            'Alcanzaste el límite temporal de consultas. Intenta nuevamente en un minuto.',
            429,
        )

    active_key = f'ai-active:{identity}'
    if not cache.add(
        active_key,
        True,
        timeout=settings.AI_REQUEST_TIMEOUT + 5,
    ):
        return _error('Ya hay una consulta en proceso.', 429)

    history = request.session.get(SESSION_HISTORY_KEY, [])
    try:
        answer = ask_power_automate(question, history)
    except (AssistantDisabled, AssistantNotConfigured):
        return _error('El asistente no está disponible en este momento.', 503)
    except AssistantTimeout:
        return _error(
            'La respuesta demoró demasiado. Intenta nuevamente más tarde.',
            504,
        )
    except AssistantRateLimited:
        return _error(
            'El servicio de inteligencia artificial alcanzó su límite temporal.',
            429,
        )
    except (AssistantConnectionError, AssistantUpstreamError):
        return _error(
            'No fue posible comunicarse con el asistente. El portal continúa operativo.',
            502,
        )
    finally:
        cache.delete(active_key)

    history.extend([
        {'role': 'user', 'content': question},
        {'role': 'assistant', 'content': answer},
    ])
    history = history[-settings.AI_MAX_HISTORY_MESSAGES:]
    request.session[SESSION_HISTORY_KEY] = history

    return JsonResponse({
        'success': True,
        'respuesta': answer,
        'conversation_id': _conversation_id(request),
    })


@require_GET
def ai_chat_history(request):
    access_error = _access_error(request)
    if access_error:
        return access_error
    return JsonResponse({
        'success': True,
        'messages': request.session.get(SESSION_HISTORY_KEY, []),
        'conversation_id': _conversation_id(request),
    })


@require_POST
def ai_chat_clear(request):
    access_error = _access_error(request)
    if access_error:
        return access_error
    request.session[SESSION_HISTORY_KEY] = []
    request.session[SESSION_CONVERSATION_KEY] = str(uuid.uuid4())
    return JsonResponse({
        'success': True,
        'conversation_id': request.session[SESSION_CONVERSATION_KEY],
    })
