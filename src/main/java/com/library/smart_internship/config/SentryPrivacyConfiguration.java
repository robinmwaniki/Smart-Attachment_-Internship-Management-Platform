package com.library.smart_internship.config;

import io.sentry.Breadcrumb;
import io.sentry.SentryEvent;
import io.sentry.protocol.SentryException;
import io.sentry.protocol.Message;
import io.sentry.SentryOptions;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * Applies a deny-by-default privacy boundary before any event leaves the API.
 * HTTP request data and user identity are deliberately excluded; the existing
 * Micrometer trace IDs remain in the normal application logs.
 */
@Configuration
public class SentryPrivacyConfiguration {

    private static final Pattern EMAIL =
            Pattern.compile("\\b[\\w.+-]+@[\\w.-]+\\.[A-Za-z]{2,}\\b");
    private static final Pattern BEARER =
            Pattern.compile("(?i)\\bBearer\\s+\\S+");
    private static final Pattern JWT =
            Pattern.compile("\\beyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\b");
    private static final Pattern PHONE =
            Pattern.compile("(?<!\\d)(?:\\+?254|0)7\\d{8}(?!\\d)");

    @Bean
    public SentryOptions.BeforeSendCallback privacySafeBeforeSend() {
        return (event, hint) -> {
            // Do not send identity, request headers/cookies/body/query or arbitrary
            // application metadata that may contain student or CV information.
            event.setUser(null);
            event.setRequest(null);
            event.setExtras(Map.of());
            event.setTags(Map.of());
            event.setBreadcrumbs(List.of());
            event.setServerName(null);

            if (containsSensitiveValue(event.getMessage() == null
                    ? null : event.getMessage().getMessage())) {
                return null;
            }

            if (event.getThrowable() != null
                    && containsSensitiveValue(event.getThrowable().getMessage())) {
                return null;
            }

            List<SentryException> exceptions = event.getExceptions();
            if (exceptions != null && exceptions.stream()
                    .anyMatch(exception -> containsSensitiveValue(exception.getValue()))) {
                return null;
            }

            return event;
        };
    }

    @Bean
    public SentryOptions.BeforeBreadcrumbCallback dropBreadcrumbs() {
        // Breadcrumb messages often contain raw URLs, form values or log arguments.
        return (breadcrumb, hint) -> null;
    }

    static boolean containsSensitiveValue(String value) {
        if (value == null || value.isBlank()) {
            return false;
        }
        return EMAIL.matcher(value).find()
                || BEARER.matcher(value).find()
                || JWT.matcher(value).find()
                || PHONE.matcher(value).find()
                || value.length() > 240;
    }
}
