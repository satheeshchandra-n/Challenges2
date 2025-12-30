public with sharing class DiabetesCareAssessment {

    public enum RiskCategory {
        WELL_CONTROLLED,
        NEEDS_ATTENTION,
        HIGH_RISK_URGENT,
        NO_DATA_AVAILABLE
    }

    // ===== INVOCABLE INPUT =====
    public class AssessmentRequest {
        @InvocableVariable(required=true)
        public Id patientId;

        @InvocableVariable(required=true)
        public Integer daysLookback;
    }

    // ===== INVOCABLE OUTPUT =====
    public class AssessmentResponse {
        @InvocableVariable
        public String riskCategory;

        @InvocableVariable
        public String recommendation;
    }

    // ===== INVOCABLE METHOD =====
    @InvocableMethod(label='Assess Diabetes Patient Lab Results')
    public static List<AssessmentResponse> Assess_Diabetes_Patient_Lab_Results(
        List<AssessmentRequest> requests
    ) {

        List<AssessmentResponse> responses = new List<AssessmentResponse>();

        if (requests == null || requests.isEmpty()) return responses;

        // Get thresholds
        Diabetes_Threshold__mdt thresholds = [
            SELECT Target_Percentage__c, Warning_Percentage__c, Critical_Percentage__c
            FROM Diabetes_Threshold__mdt
            WHERE DeveloperName = 'Standard_Diabetes_Thresholds'
            LIMIT 1
        ];

        Set<Id> patientIds = new Set<Id>();
        Integer lookbackDays = 30; // default

        for (AssessmentRequest req : requests) {
            patientIds.add(req.patientId);
            lookbackDays = req.daysLookback; // Use input from request
        }

        // Query CareObservations using dynamic date filter
        List<CareObservation> observations = [
            SELECT ObservedSubjectId, ObservedValueNumerator
            FROM CareObservation
            WHERE ObservedSubjectId IN :patientIds
              AND ObservationStatus = 'final'
              AND ObservedValueNumerator != null
              AND CreatedDate >= :System.today().addDays(-lookbackDays)
            ORDER BY CreatedDate DESC
        ];

        // Map latest HbA1c per patient
        Map<Id, Decimal> patientHbA1cMap = new Map<Id, Decimal>();
        for (CareObservation obs : observations) {
            if (!patientHbA1cMap.containsKey(obs.ObservedSubjectId)) {
                patientHbA1cMap.put(obs.ObservedSubjectId, obs.ObservedValueNumerator);
            }
        }

        // Build responses
        for (AssessmentRequest req : requests) {
            AssessmentResponse resp = new AssessmentResponse();
            Decimal hba1c = patientHbA1cMap.get(req.patientId);

            if (hba1c == null) {
                resp.riskCategory = RiskCategory.NO_DATA_AVAILABLE.name();
                resp.recommendation = 'No HbA1c data available. Schedule lab test.';
            }
            else if (hba1c >= thresholds.Critical_Percentage__c) {
                resp.riskCategory = RiskCategory.HIGH_RISK_URGENT.name();
                resp.recommendation = 'Critical HbA1c (' + hba1c + '%). Immediate clinical intervention required.';
            }
            else if (hba1c >= thresholds.Warning_Percentage__c) {
                resp.riskCategory = RiskCategory.NEEDS_ATTENTION.name();
                resp.recommendation = 'Elevated HbA1c (' + hba1c + '%). Review medication and lifestyle plan.';
            }
            else {
                resp.riskCategory = RiskCategory.WELL_CONTROLLED.name();
                resp.recommendation = 'HbA1c within target (' + hba1c + '%). Continue current care plan.';
            }

            responses.add(resp);
        }

        return responses;
    }
}
