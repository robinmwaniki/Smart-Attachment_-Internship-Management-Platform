package com.library.smart_internship.config;

import io.sentry.Breadcrumb;
import io.sentry.Hint;
import io.sentry.protocol.Request;
import io.sentry.SentryEvent;
import io.sentry.protocol.Message;
import io.sentry.protocol.User;
import org.junit.jupiter.api.Test;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;

class SentryPrivacyConfigurationTest {

    private final SentryPrivacyConfiguration configuration = new SentryPrivacyConfiguration();

    @Test
    void removesIdentityRequestMetadataExtrasTagsAndBreadcrumbs() {
        SentryEvent event = new SentryEvent();
        event.setUser(new User());
        event.setRequest(new Request());
        event.setExtras(Map.of("email", "student@example.com"));
        event.setTags(Map.of("studentId", "12345678"));
        event.setBreadcrumbs(List.of(new Breadcrumb("submitted application")));

        SentryEvent result = configuration.privacySafeBeforeSend().execute(event, new Hint());

        assertNotNull(result);
        assertNull(result.getUser());
        assertNull(result.getRequest());
        assertTrue(result.getExtras().isEmpty());
        assertTrue(result.getTags().isEmpty());
        assertTrue(result.getBreadcrumbs().isEmpty());
        assertNull(result.getServerName());
    }

    @Test
    void dropsEventsWhoseMessageContainsPersonalInformation() {
        SentryEvent event = new SentryEvent(null);
        Message message = new Message();
        message.setMessage("Failed to process student@example.com");
        event.setMessage(message);

        assertNull(configuration.privacySafeBeforeSend().execute(event, new Hint()));
    }

    @Test
    void dropsBreadcrumbsInsteadOfForwardingPotentialFormData() {
        assertNull(configuration.dropBreadcrumbs().execute(
                new Breadcrumb("submitted CV for student@example.com"), new Hint()));
    }

    @Test
    void keepsOrdinaryOperationalErrorMessages() {
        assertFalse(SentryPrivacyConfiguration.containsSensitiveValue(
                "Database connection timed out while loading placement records"));
    }
}
